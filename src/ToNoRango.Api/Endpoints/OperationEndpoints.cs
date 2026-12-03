using ToNoRango.Application.Marketing;
using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Payments;
using System.Security.Claims;
using ToNoRango.Application.Contracts;
using ToNoRango.Application.Delivery;
using ToNoRango.Application.Feedback;
using ToNoRango.Application.Orders;
using ToNoRango.Application.Pdv;
using ToNoRango.Domain.Identity;

namespace ToNoRango.Api.Endpoints;

/// <summary>Kitchen item steps, the register (PDV), courier assignment and customer reviews.</summary>
internal static class OperationEndpoints
{
    private const string Establishment = "/establishments/{establishmentId:guid}";

    public sealed record StartTrackingRequest(Guid? CourierId);

    public static IEndpointRouteBuilder MapOperationEndpoints(this IEndpointRouteBuilder app)
    {
        var admin = app.MapGroup("/api/admin").WithTags("Operação");
        admin.AddEndpointFilter(Access.RequireTenantAccess);
        var operations = admin.MapGroup(string.Empty).RequireModule(Modules.Pedidos);

        operations.MapPatch("/orders/{orderId:guid}/items/{itemId:guid}/prep", async (
            Guid orderId, Guid itemId, AdvanceItemRequest request, HttpContext http, OrderService service, CancellationToken ct) =>
            (await service.AdvanceItemAsync(orderId, itemId, request.Status, http.Actor(), ct)).ToHttpResult())
        .WithName("AvancarItemCozinha");

        operations.MapGroup(string.Empty)
            .RequireRoles(UserRole.Owner, UserRole.Manager, UserRole.Attendant)
            .RequireModule(Modules.Rastreio)
            .MapPost("/orders/{orderId:guid}/courier", async (
                Guid orderId, StartTrackingRequest request, DeliveryTrackingService service, CancellationToken ct) =>
                (await service.StartAsync(orderId, request.CourierId, ct)).ToHttpResult())
            .WithName("AtribuirEntregador");

        operations.MapGroup(string.Empty)
            .RequireRoles(UserRole.Owner, UserRole.Manager, UserRole.Attendant)
            .MapPost("/orders/{orderId:guid}/delivery-issue/resolve", async (
                Guid orderId, HttpContext http, DeliveryTrackingService service, CancellationToken ct) =>
                (await service.ResolveIssueAsync(orderId, http.Actor(), ct)).ToHttpResult())
            .WithName("ResolverProblemaEntrega");

        var cashiers = operations.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager, UserRole.Attendant);

        cashiers.MapGet($"{Establishment}/pdv", async (Guid establishmentId, PdvService service, CancellationToken ct) =>
            (await service.GetAsync(establishmentId, ct)).ToHttpResult());

        cashiers.MapPost($"{Establishment}/pdv/open", async (Guid establishmentId, OpenCashRequest request, HttpContext http, PdvService service, CancellationToken ct) =>
            (await service.OpenAsync(establishmentId, request, http.Actor(), ct)).ToHttpResult());

        cashiers.MapPost($"{Establishment}/pdv/supply", async (Guid establishmentId, CashMovementRequest request, HttpContext http, PdvService service, CancellationToken ct) =>
            (await service.SupplyAsync(establishmentId, request, http.Actor(), ct)).ToHttpResult());

        cashiers.MapPost($"{Establishment}/pdv/withdraw", async (Guid establishmentId, CashMovementRequest request, HttpContext http, PdvService service, CancellationToken ct) =>
            (await service.WithdrawAsync(establishmentId, request, http.Actor(), ct)).ToHttpResult());

        cashiers.MapPost($"{Establishment}/pdv/close", async (Guid establishmentId, CloseCashRequest request, HttpContext http, PdvService service, CancellationToken ct) =>
            (await service.CloseAsync(establishmentId, request, http.Actor(), ct)).ToHttpResult());

        cashiers.MapPost($"{Establishment}/pdv/sales", async (Guid establishmentId, CounterSaleRequest request, HttpContext http, PdvService service, CancellationToken ct) =>
            (await service.SellAsync(establishmentId, request, http.Actor(), CanDiscount(http), ct)).ToHttpResult());

        // Pix/card through Mercado Pago at the counter: the screen polls here; Pix is re-read at the gateway.
        cashiers.MapPost($"{Establishment}/pdv/sales/{{orderId:guid}}/settle", async (Guid establishmentId, Guid orderId, HttpContext http, PdvService service, PaymentService payments, IOrderRepository orders, CancellationToken ct) =>
        {
            if (await orders.GetByIdAsync(orderId, ct) is { } order && order.EstablishmentId == establishmentId)
            {
                await payments.GetCurrentAsync(order.Code, ct);
            }

            return (await service.SettleOnlineAsync(establishmentId, orderId, http.Actor(), ct)).ToHttpResult();
        });

        cashiers.MapPost($"{Establishment}/pdv/sales/{{orderId:guid}}/abandon", async (Guid establishmentId, Guid orderId, HttpContext http, PdvService service, CancellationToken ct) =>
            (await service.AbandonOnlineAsync(establishmentId, orderId, http.Actor(), ct)).ToHttpResult());

        cashiers.MapPost($"{Establishment}/pdv/orders/{{orderId:guid}}/receive", async (Guid establishmentId, Guid orderId, ReceiveOrderRequest request, HttpContext http, PdvService service, CancellationToken ct) =>
            (await service.ReceiveAsync(establishmentId, orderId, request, http.Actor(), ct)).ToHttpResult());

        // Pedido do WhatsApp ou do cardápio chega com valor fechado: incluir algo só com a senha do gerente.
        cashiers.MapPost($"{Establishment}/pdv/orders/{{orderId:guid}}/items", async (Guid establishmentId, Guid orderId, ExtraItemsRequest request, HttpContext http, PdvService service, CancellationToken ct) =>
            (await service.AddExtraItemsAsync(establishmentId, orderId, request, http.Actor(), ct)).ToHttpResult())
            .RequireRateLimiting("login");

        cashiers.MapGet($"{Establishment}/tables", async (Guid establishmentId, PdvService service, CancellationToken ct) =>
            (await service.ListTablesAsync(establishmentId, ct)).ToHttpResult());

        cashiers.MapPost($"{Establishment}/tables/{{table}}/orders", async (Guid establishmentId, string table, TableOrderRequest request, HttpContext http, PdvService service, CancellationToken ct) =>
            (await service.TakeTableOrderAsync(establishmentId, table, request, ActorName(http), ct)).ToHttpResult());

        cashiers.MapPost($"{Establishment}/tables/{{table}}/close", async (Guid establishmentId, string table, CloseTableRequest request, HttpContext http, PdvService service, CancellationToken ct) =>
            (await service.CloseTableAsync(establishmentId, table, request, http.Actor(), ct)).ToHttpResult());

        // Undoing a sale moves money out of the register, so it needs a manager.
        operations.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager)
            .MapPost($"{Establishment}/pdv/sales/{{orderId:guid}}/cancel", async (Guid establishmentId, Guid orderId, CancelSaleRequest request, HttpContext http, PdvService service, CancellationToken ct) =>
                (await service.CancelSaleAsync(establishmentId, orderId, request, http.Actor(), ct)).ToHttpResult());

        // A senha do gerente: o caixa pede antes de mudar um pedido de valor fechado.
        var pinManagers = operations.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager);

        pinManagers.MapGet($"{Establishment}/manager-pin", async (Guid establishmentId, IEstablishmentRepository establishments, CancellationToken ct) =>
            await establishments.GetByIdAsync(establishmentId, ct) is { } establishment
                ? Results.Ok(new { configured = establishment.ManagerPinHash is not null })
                : Results.NotFound());

        pinManagers.MapPut($"{Establishment}/manager-pin", async (Guid establishmentId, ManagerPinRequest request, PdvService service, CancellationToken ct) =>
            (await service.SetManagerPinAsync(establishmentId, request, ct)).ToHttpResult());

        operations.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager)
            .MapGet($"{Establishment}/ratings", async (Guid establishmentId, int? days, RatingService service, CancellationToken ct) =>
                (await service.SummaryAsync(establishmentId, days ?? 30, ct)).ToHttpResult());

        var marketing = admin.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager);
        marketing.MapGet($"{Establishment}/coupons", async (Guid establishmentId, CouponService service, CancellationToken ct) =>
            Results.Ok(await service.ListAsync(establishmentId, ct)));
        marketing.MapPost($"{Establishment}/coupons", async (Guid establishmentId, CouponRequest request, CouponService service, CancellationToken ct) =>
            (await service.SaveAsync(establishmentId, null, request, ct)).ToHttpResult());
        marketing.MapPut($"{Establishment}/coupons/{{couponId:guid}}", async (Guid establishmentId, Guid couponId, CouponRequest request, CouponService service, CancellationToken ct) =>
            (await service.SaveAsync(establishmentId, couponId, request, ct)).ToHttpResult());
        marketing.MapDelete($"{Establishment}/coupons/{{couponId:guid}}", async (Guid establishmentId, Guid couponId, CouponService service, CancellationToken ct) =>
            (await service.DeleteAsync(establishmentId, couponId, ct)).ToHttpResult());

        marketing.MapGet($"{Establishment}/winback", async (Guid establishmentId, WinBackService service, CancellationToken ct) =>
            (await service.GetAsync(establishmentId, ct)).ToHttpResult());
        marketing.MapPut($"{Establishment}/winback", async (Guid establishmentId, WinBackRequest request, WinBackService service, CancellationToken ct) =>
            (await service.SaveAsync(establishmentId, request, ct)).ToHttpResult());

        marketing.MapGet($"{Establishment}/cashback", async (Guid establishmentId, CashbackService service, CancellationToken ct) =>
            (await service.GetAsync(establishmentId, ct)).ToHttpResult());
        marketing.MapPut($"{Establishment}/cashback", async (Guid establishmentId, CashbackSettingsRequest request, CashbackService service, CancellationToken ct) =>
            (await service.SaveAsync(establishmentId, request, ct)).ToHttpResult());

        var publicGroup = app.MapGroup("/api/public").WithTags("Público");

        publicGroup.MapGet("/establishments/{slug}/cashback", async (string slug, CashbackService service, CancellationToken ct) =>
            (await service.ProgramAsync(slug, ct)).ToHttpResult()).RequireRateLimiting("public");
        publicGroup.MapPost("/establishments/{slug}/cashback/code", async (string slug, CashbackCodeRequest request, CashbackService service, CancellationToken ct) =>
            (await service.RequestCodeAsync(slug, request, ct)).ToHttpResult()).RequireRateLimiting("public");
        publicGroup.MapPost("/establishments/{slug}/cashback/verify", async (string slug, CashbackVerifyRequest request, CashbackService service, CancellationToken ct) =>
            (await service.VerifyAsync(slug, request, ct)).ToHttpResult()).RequireRateLimiting("public");
        publicGroup.MapGet("/establishments/{slug}/estimate", async (string slug, string? district, ToNoRango.Application.Orders.DeliveryEstimateService service, CancellationToken ct) =>
            (await service.BySlugAsync(slug, district, ct)).ToHttpResult()).RequireRateLimiting("public");

        publicGroup.MapPut("/establishments/{slug}/cart-draft", async (string slug, CartDraftRequest request, CartDraftService service, CancellationToken ct) =>
            (await service.SaveAsync(slug, request, ct)).ToHttpResult())
            .RequireRateLimiting("public");

        publicGroup.MapGet("/cart-drafts/{id:guid}", async (Guid id, CartDraftService service, CancellationToken ct) =>
            (await service.GetAsync(id, ct)).ToHttpResult())
            .RequireRateLimiting("public");

        publicGroup.MapGet("/establishments/{slug}/coupon", async (string slug, string code, long subtotalInCents, string? phone, CouponService service, CancellationToken ct) =>
            (await service.CheckAsync(slug, code, subtotalInCents, ct, phone)).ToHttpResult())
            .RequireRateLimiting("public");

        publicGroup.MapGet("/orders/{code}/rating", async (string code, RatingService service, CancellationToken ct) =>
            (await service.GetStateAsync(code, ct)).ToHttpResult());

        publicGroup.MapPost("/orders/{code}/rating", async (string code, RateOrderRequest request, RatingService service, CancellationToken ct) =>
            (await service.RateAsync(code, request, ct)).ToHttpResult())
            .RequireRateLimiting("public");

        return app;
    }

    /// <summary>The person's name for the kitchen and the bill; falls back to the e-mail.</summary>
    private static string ActorName(HttpContext http) =>
        http.User.FindFirstValue("name") ?? http.User.FindFirstValue(System.IdentityModel.Tokens.Jwt.JwtRegisteredClaimNames.Name) ?? http.Actor();

    private static bool CanDiscount(HttpContext http) =>
        http.IsPlatform() || http.User.FindFirstValue("role") is nameof(UserRole.Owner) or nameof(UserRole.Manager);
}
