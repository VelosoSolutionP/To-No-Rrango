using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Catalog;
using ToNoRango.Application.Delivery;
using ToNoRango.Application.Inventory;
using ToNoRango.Application.Orders;
using ToNoRango.Application.Parties;
using ToNoRango.Application.Payments;
using ToNoRango.Domain.Delivery;

namespace ToNoRango.Api.Endpoints;

internal static class PublicEndpoints
{
    public static IEndpointRouteBuilder MapPublicEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/public").WithTags("Público");

        group.MapGet("/establishments/{slug}/menu", async (
            string slug,
            MenuService menuService,
            CancellationToken cancellationToken) =>
        {
            var result = await menuService.GetPublicMenuAsync(slug, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("ObterCardapioPublico")
        .AllowAnonymous();

        group.MapPost("/establishments/{slug}/orders", async (
            string slug,
            CreateOrderRequest request,
            OrderService orderService,
            CancellationToken cancellationToken) =>
        {
            var result = await orderService.CreateAsync(slug, request, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("CriarPedidoPublico")
        .RequireRateLimiting("public")
        .AllowAnonymous();

        group.MapGet("/orders/{code}", async (
            string code,
            OrderService orderService,
            CancellationToken cancellationToken) =>
        {
            var result = await orderService.TrackAsync(code, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("AcompanharPedido")
        .AllowAnonymous();

        group.MapGet("/orders/{code}/kitchen-camera", async (string code, HttpContext http, KitchenCameraService camera, CancellationToken cancellationToken) =>
        {
            var frame = await camera.ViewAsync(code, cancellationToken);
            http.Response.Headers.CacheControl = "no-store";
            http.Response.Headers.XContentTypeOptions = "nosniff";
            return frame is null ? Results.NoContent() : Results.File(frame, "image/jpeg");
        })
        .RequireRateLimiting("camera")
        .AllowAnonymous();

        var quotes = group.MapGroup("/quotes/{token}").RequireRateLimiting("public").AllowAnonymous();

        quotes.MapGet(string.Empty, async (string token, QuotationService service, CancellationToken ct) =>
            (await service.PageAsync(token, ct)).ToHttpResult());

        quotes.MapPost("/proposal", async (string token, HttpRequest request, QuotationService service, CancellationToken ct) =>
        {
            if (request.ContentLength > SupplierDocument.MaxBytes + 100_000 || !request.HasFormContentType)
            {
                return Results.Problem(title: "quotation.invalid", detail: "Envie os preços e um arquivo de até 5 MB.", statusCode: StatusCodes.Status400BadRequest);
            }

            var form = await request.ReadFormAsync(ct);
            SubmitBidRequest? proposal;

            try
            {
                proposal = System.Text.Json.JsonSerializer.Deserialize<SubmitBidRequest>(form["proposal"].ToString(), System.Text.Json.JsonSerializerOptions.Web);
            }
            catch (System.Text.Json.JsonException)
            {
                proposal = null;
            }

            if (proposal is null || form.Files.GetFile("file") is not { Length: > 0 and <= SupplierDocument.MaxBytes } file)
            {
                return Results.Problem(title: "quotation.invalid", detail: "Preencha os preços e anexe o seu orçamento (até 5 MB).", statusCode: StatusCodes.Status400BadRequest);
            }

            using var buffer = new MemoryStream();
            await file.CopyToAsync(buffer, ct);
            return (await service.SubmitAsync(token, proposal, file.FileName, buffer.ToArray(), ct)).ToHttpResult();
        })
        .DisableAntiforgery();

        quotes.MapPost("/counter", async (string token, CounterRequest request, QuotationService service, CancellationToken ct) =>
            (await service.CounterAsync(token, request, ct)).ToHttpResult());

        quotes.MapPost("/decline", async (string token, QuotationService service, CancellationToken ct) =>
            (await service.DeclineAsync(token, ct)).ToHttpResult());

        var accounting = group.MapGroup("/accounting/{token}").RequireRateLimiting("public").AllowAnonymous();

        accounting.MapGet(string.Empty, async (string token, ToNoRango.Application.Fiscal.AccountingService service, CancellationToken ct) =>
            (await service.PageAsync(token, ct)).ToHttpResult());

        accounting.MapGet("/{year:int}/{month:int}", async (string token, int year, int month, HttpContext http, ToNoRango.Application.Fiscal.AccountingService service, CancellationToken ct) =>
        {
            var file = await service.PublicFileAsync(token, year, month, ct);
            http.Response.Headers.CacheControl = "no-store";
            return file.IsFailure ? file.ToHttpResult() : Results.File(file.Value.Data, "application/zip", file.Value.FileName);
        });

        group.MapGet("/media/{id:guid}", async (Guid id, HttpContext http, ToNoRango.Application.Media.MediaService media, CancellationToken cancellationToken) =>
        {
            var file = await media.GetAsync(id, cancellationToken);

            if (file is null)
            {
                return Results.NotFound();
            }

            http.Response.Headers.CacheControl = "public, max-age=31536000, immutable";
            http.Response.Headers.XContentTypeOptions = "nosniff";

            return Results.File(file.Data, file.ContentType);
        })
        .AllowAnonymous();

        group.MapGet("/establishments/{slug}/checkout-options", async (
            string slug,
            IEstablishmentRepository establishments,
            IRepository<DeliveryZone> zones,
            PaymentService payments,
            CancellationToken cancellationToken) =>
        {
            var establishment = await establishments.GetBySlugAsync(slug, cancellationToken);

            if (establishment is null)
            {
                return Results.NotFound();
            }

            var hasZones = await zones.AnyAsync(zone => zone.EstablishmentId == establishment.Id && zone.IsActive, cancellationToken);

            return Results.Ok(await payments.GetCheckoutOptionsAsync(establishment.TenantId, establishment.Id, hasZones, cancellationToken));
        })
        .AllowAnonymous();

        group.MapGet("/establishments/{slug}/delivery-quote", async (
            string slug,
            string district,
            DeliveryService delivery,
            CancellationToken cancellationToken) =>
            (await delivery.QuoteBySlugAsync(slug, district, cancellationToken)).ToHttpResult())
        .AllowAnonymous();

        group.MapGet("/lookups/cep/{cep}", async (string cep, PartyService parties, CancellationToken cancellationToken) =>
            (await parties.LookupCepAsync(cep, cancellationToken)).ToHttpResult())
        .RequireRateLimiting("public")
        .AllowAnonymous();

        group.MapGet("/orders/{code}/events", async (
            string code,
            OrderService orders,
            IOrderEvents events,
            CancellationToken cancellationToken) =>
        {
            var order = await orders.TrackAsync(code, cancellationToken);

            return order.IsFailure
                ? order.ToHttpResult()
                : Results.ServerSentEvents(events.ListenAsync(code, TimeSpan.FromSeconds(25), cancellationToken));
        })
        .AllowAnonymous();

        group.MapGet("/orders/{code}/payment-options", async (
            string code,
            IOrderRepository orders,
            PaymentService payments,
            CancellationToken cancellationToken) =>
        {
            var order = await orders.GetByCodeAsync(code, cancellationToken);

            return order is null
                ? Results.NotFound()
                : Results.Ok(await payments.GetCheckoutOptionsAsync(order.TenantId, order.EstablishmentId, false, cancellationToken));
        })
        .AllowAnonymous();

        group.MapGet("/orders/{code}/tracking", async (string code, DeliveryTrackingService tracking, CancellationToken cancellationToken) =>
            Results.Ok(await tracking.GetPublicAsync(code, cancellationToken)))
        .RequireRateLimiting("public")
        .AllowAnonymous();

        group.MapGet("/tracking/{token}", async (string token, DeliveryTrackingService tracking, CancellationToken cancellationToken) =>
            Results.Ok(await tracking.GetCourierSessionAsync(token, cancellationToken)))
        .RequireRateLimiting("public")
        .AllowAnonymous();

        group.MapPost("/tracking/{token}/position", async (string token, CourierPositionRequest request, DeliveryTrackingService tracking, CancellationToken cancellationToken) =>
            (await tracking.ReportPositionAsync(token, request, cancellationToken)).ToHttpResult())
        .RequireRateLimiting("public")
        .AllowAnonymous();

        group.MapPost("/tracking/{token}/issue", async (string token, DeliveryIssueRequest request, DeliveryTrackingService tracking, CancellationToken cancellationToken) =>
            (await tracking.ReportIssueAsync(token, request, cancellationToken)).ToHttpResult())
        .RequireRateLimiting("public")
        .AllowAnonymous();

        group.MapPost("/tracking/{token}/finish", async (string token, DeliveryTrackingService tracking) =>
        {
            await tracking.FinishAsync(token);
            return Results.NoContent();
        })
        .RequireRateLimiting("public")
        .AllowAnonymous();

        group.MapGet("/orders/{code}/payment", async (string code, PaymentService payments, CancellationToken cancellationToken) =>
            (await payments.GetCurrentAsync(code, cancellationToken)).ToHttpResult())
        .AllowAnonymous();

        group.MapPost("/orders/{code}/payments/pix", async (
            string code,
            CreatePixRequest request,
            PaymentService payments,
            CancellationToken cancellationToken) =>
            (await payments.CreatePixAsync(code, request, cancellationToken)).ToHttpResult())
        .RequireRateLimiting("public")
        .AllowAnonymous();

        group.MapPost("/orders/{code}/payments/checkout", async (string code, PaymentService payments, CancellationToken cancellationToken) =>
            (await payments.CreateCheckoutLinkAsync(code, cancellationToken)).ToHttpResult())
        .RequireRateLimiting("public")
        .AllowAnonymous();

        group.MapPost("/orders/{code}/payments/checkout/confirm", async (
            string code,
            ConfirmCheckoutRequest request,
            PaymentService payments,
            CancellationToken cancellationToken) =>
            (await payments.ConfirmCheckoutAsync(code, request, cancellationToken)).ToHttpResult())
        .RequireRateLimiting("public")
        .AllowAnonymous();

        group.MapPost("/orders/{code}/payments/card", async (
            string code,
            CreateCardRequest request,
            PaymentService payments,
            CancellationToken cancellationToken) =>
            (await payments.CreateCardAsync(code, request, cancellationToken)).ToHttpResult())
        .RequireRateLimiting("public")
        .AllowAnonymous();

        return app;
    }
}
