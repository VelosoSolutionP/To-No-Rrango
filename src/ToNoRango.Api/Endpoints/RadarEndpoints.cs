using System.Security.Claims;
using ToNoRango.Application.Abstractions;
using ToNoRango.Domain.Identity;
using ToNoRango.Infrastructure.Radar;

namespace ToNoRango.Api.Endpoints;

/// <summary>
/// Radar Regional de Preços. É dado da plataforma, não de uma loja: só opera quem é do tenant dono
/// (Radar:OperatorTenantId) ou quem traz a chave da plataforma. As lojas clientes recebem o alerta no WhatsApp.
/// </summary>
internal static class RadarEndpoints
{
    public static IEndpointRouteBuilder MapRadarEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/admin/radar").WithTags("Radar de preços");

        group.AddEndpointFilter(Access.RequireTenantAccess);

        // /access é a única rota aberta a qualquer usuário logado: o painel só pergunta se mostra a aba.
        group.MapGet("/access", (HttpContext http, RadarOptions options) => Results.Ok(new { allowed = IsOperator(http, options) }));

        var operators = group.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager);

        operators.AddEndpointFilter(async (context, next) =>
            IsOperator(context.HttpContext, context.HttpContext.RequestServices.GetRequiredService<RadarOptions>())
                ? await next(context)
                : Results.Problem(title: "access.forbidden", detail: "O Radar é operado só pela plataforma.", statusCode: StatusCodes.Status403Forbidden));

        operators.MapGet(string.Empty, async (RadarService service, CancellationToken ct) => Results.Ok(await service.OverviewAsync(ct)));

        operators.MapPost("/products", async (RadarProductRequest request, RadarService service, CancellationToken ct) => Reply(await service.SaveProductAsync(null, request, ct)));
        operators.MapPut("/products/{id:guid}", async (Guid id, RadarProductRequest request, RadarService service, CancellationToken ct) => Reply(await service.SaveProductAsync(id, request, ct)));
        operators.MapDelete("/products/{id:guid}", async (Guid id, RadarService service, CancellationToken ct) => Reply(await service.DeleteProductAsync(id, ct)));

        operators.MapPost("/markets", async (RadarMarketRequest request, RadarService service, CancellationToken ct) => Reply(await service.SaveMarketAsync(null, request, ct)));
        operators.MapPut("/markets/{id:guid}", async (Guid id, RadarMarketRequest request, RadarService service, CancellationToken ct) => Reply(await service.SaveMarketAsync(id, request, ct)));
        operators.MapPost("/markets/{id:guid}/resume", async (Guid id, RadarService service, CancellationToken ct) => Reply(await service.ResumeMarketAsync(id, ct)));

        operators.MapPost("/flyers", async (RadarFlyerRequest request, RadarService service, CancellationToken ct) => Reply(await service.IngestFlyerAsync(request, ct)));
        operators.MapPost("/receipts", async (RadarReceiptRequest request, RadarService service, IHttpClientFactory http, CancellationToken ct) =>
            Reply(await service.IngestReceiptAsync(request, http, ct)));

        operators.MapPost("/alerts/acknowledge", async (RadarService service, CancellationToken ct) => Reply(await service.AcknowledgeAsync(null, ct)));
        operators.MapPost("/alerts/{id:guid}/acknowledge", async (Guid id, RadarService service, CancellationToken ct) => Reply(await service.AcknowledgeAsync(id, ct)));

        // Aba Compras: de cada loja (Dono/Gerente), com o BI de economia e lucro dela.
        var shop = group.MapGroup("/shop/{establishmentId:guid}").RequireRoles(UserRole.Owner, UserRole.Manager);

        shop.MapGet(string.Empty, async (Guid establishmentId, IEstablishmentRepository establishments, RadarShopService service, CancellationToken ct) =>
            await establishments.GetByIdAsync(establishmentId, ct) is null ? Results.NotFound() : Results.Ok(await service.ShopAsync(establishmentId, ct)));

        shop.MapGet("/bi", async (Guid establishmentId, int? days, IEstablishmentRepository establishments, RadarShopService service, CancellationToken ct) =>
            await establishments.GetByIdAsync(establishmentId, ct) is null ? Results.NotFound() : Results.Ok(await service.BiAsync(establishmentId, days ?? 30, ct)));

        shop.MapPost("/purchases", async (Guid establishmentId, RadarPurchaseRequest request, IEstablishmentRepository establishments, RadarShopService service, CancellationToken ct) =>
        {
            if (await establishments.GetByIdAsync(establishmentId, ct) is not { } establishment)
            {
                return Results.NotFound();
            }

            var (ok, error) = await service.RegisterAsync(establishment, request, ct);
            return ok ? Results.Ok(new { saved = true }) : Results.Problem(title: "radar.invalid", detail: error, statusCode: StatusCodes.Status400BadRequest);
        });

        shop.MapDelete("/purchases/{id:guid}", async (Guid establishmentId, Guid id, IEstablishmentRepository establishments, RadarShopService service, CancellationToken ct) =>
            await establishments.GetByIdAsync(establishmentId, ct) is null || !await service.DeleteAsync(establishmentId, id, ct) ? Results.NotFound() : Results.Ok(new { deleted = true }));

        return app;
    }

    private static bool IsOperator(HttpContext http, RadarOptions options) =>
        options.Enabled
        && (http.IsPlatform()
            || (options.OperatorTenantId is { } operatorTenant
                && Guid.TryParse(http.User.FindFirstValue(Access.TenantClaim), out var tenant)
                && tenant == operatorTenant));

    private static IResult Reply(RadarResult result) =>
        result.Ok
            ? Results.Ok(new { created = result.Created, message = result.Error })
            : Results.Problem(title: "radar.invalid", detail: result.Error, statusCode: StatusCodes.Status400BadRequest);
}
