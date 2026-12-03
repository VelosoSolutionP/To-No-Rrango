using ToNoRango.Application.Catalog;
using ToNoRango.Application.Contracts;
using ToNoRango.Application.Establishments;
using ToNoRango.Application.Orders;
using ToNoRango.Domain.Identity;
using ToNoRango.Domain.Orders;
using ToNoRango.Infrastructure.Persistence;

namespace ToNoRango.Api.Endpoints;

internal static class AdminEndpoints
{
    public static IEndpointRouteBuilder MapAdminEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/admin").WithTags("Administração");

        group.AddEndpointFilter(Access.RequireTenantAccess);

        var managers = group.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager);
        var owners = group.MapGroup(string.Empty).RequireRoles(UserRole.Owner);
        var catalog = group.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager).RequireModule(Modules.Cardapio);
        var operations = group.MapGroup(string.Empty).RequireModule(Modules.Pedidos);

        group.MapGet("/establishments", async (
            EstablishmentService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.ListAsync(cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("ListarEstabelecimentos");

        group.MapGet("/establishments/{establishmentId:guid}", async (
            Guid establishmentId,
            EstablishmentService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.GetByIdAsync(establishmentId, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("ObterEstabelecimento");

        owners.MapPost("/establishments", async (
            CreateEstablishmentRequest request,
            EstablishmentService service,
            ITenantContext tenantContext,
            CancellationToken cancellationToken) =>
        {
            if (tenantContext.CurrentTenantId != request.TenantId)
            {
                return Results.Problem(
                    title: "tenant.mismatch",
                    detail: "O tenant do corpo não corresponde ao tenant autenticado.",
                    statusCode: StatusCodes.Status403Forbidden);
            }

            var result = await service.CreateAsync(request, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("CriarEstabelecimento");

        managers.MapPut("/establishments/{establishmentId:guid}", async (
            Guid establishmentId,
            UpdateEstablishmentRequest request,
            EstablishmentService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.UpdateAsync(establishmentId, request, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("AtualizarEstabelecimento");

        group.MapGet("/establishments/{establishmentId:guid}/menu", async (
            Guid establishmentId,
            MenuService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.GetAdminMenuAsync(establishmentId, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("ObterCardapioAdministrativo");

        catalog.MapPost("/establishments/{establishmentId:guid}/categories", async (
            Guid establishmentId,
            CreateCategoryRequest request,
            MenuService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.CreateCategoryAsync(establishmentId, request, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("CriarCategoria");

        catalog.MapPut("/categories/{categoryId:guid}", async (
            Guid categoryId,
            UpdateCategoryRequest request,
            MenuService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.UpdateCategoryAsync(categoryId, request, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("AtualizarCategoria");

        catalog.MapPatch("/categories/{categoryId:guid}/active", async (
            Guid categoryId,
            SetMenuActiveRequest request,
            MenuService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.SetCategoryActiveAsync(categoryId, request.IsActive, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("AlterarCategoriaAtiva");

        catalog.MapDelete("/categories/{categoryId:guid}", async (
            Guid categoryId,
            MenuService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.DeactivateCategoryAsync(categoryId, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("DesativarCategoria");

        catalog.MapPost("/establishments/{establishmentId:guid}/items", async (
            Guid establishmentId,
            CreateMenuItemRequest request,
            MenuService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.CreateItemAsync(establishmentId, request, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("CriarItem");

        catalog.MapPut("/items/{itemId:guid}", async (
            Guid itemId,
            UpdateMenuItemRequest request,
            MenuService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.UpdateItemAsync(itemId, request, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("AtualizarItem");

        catalog.MapDelete("/items/{itemId:guid}", async (
            Guid itemId,
            MenuService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.DeactivateItemAsync(itemId, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("DesativarItem");

        catalog.MapPatch("/items/{itemId:guid}/active", async (
            Guid itemId,
            SetMenuActiveRequest request,
            MenuService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.SetItemActiveAsync(itemId, request.IsActive, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("AlterarItemAtivo");

        catalog.MapPatch("/items/{itemId:guid}/image", async (Guid itemId, SetItemImageRequest request, MenuService service, CancellationToken cancellationToken) =>
            (await service.SetItemImageAsync(itemId, request.ImageUrl, cancellationToken)).ToHttpResult())
        .WithName("AlterarFotoDoItem");

        catalog.MapPatch("/items/{itemId:guid}/availability", async (
            Guid itemId,
            SetMenuAvailabilityRequest request,
            MenuService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.SetItemAvailabilityAsync(itemId, request.IsAvailable, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("AlterarDisponibilidadeItem");

        operations.MapGet("/establishments/{establishmentId:guid}/orders", async (
            Guid establishmentId,
            OrderStatus? status,
            int? take,
            OrderService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.ListAsync(establishmentId, status, take ?? 50, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("ListarPedidos");

        operations.MapPatch("/orders/{orderId:guid}/status", async (
            Guid orderId,
            UpdateOrderStatusRequest request,
            HttpContext http,
            OrderService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.UpdateStatusAsync(orderId, request with { ChangedBy = http.Actor() }, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("AtualizarStatusPedido");

        var kitchenStaff = operations.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager, UserRole.Attendant, UserRole.Kitchen);

        kitchenStaff.MapGet("/establishments/{establishmentId:guid}/kitchen-camera", async (Guid establishmentId, KitchenCameraService service, CancellationToken ct) =>
            (await service.GetAsync(establishmentId, ct)).ToHttpResult());

        operations.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager).MapPut("/establishments/{establishmentId:guid}/kitchen-camera", async (Guid establishmentId, KitchenCameraRequest request, KitchenCameraService service, CancellationToken ct) =>
            (await service.SaveAsync(establishmentId, request, ct)).ToHttpResult());

        kitchenStaff.MapPost("/establishments/{establishmentId:guid}/kitchen-camera/frame", async (Guid establishmentId, HttpRequest request, KitchenCameraService service, CancellationToken ct) =>
        {
            if (!request.HasFormContentType || (await request.ReadFormAsync(ct)).Files.GetFile("file") is not { Length: <= KitchenCameraRules.MaxFrameBytes } file)
            {
                return Results.Problem(title: "camera.invalid_frame", detail: "Imagem da câmera inválida.", statusCode: StatusCodes.Status400BadRequest);
            }

            using var buffer = new MemoryStream();
            await file.CopyToAsync(buffer, ct);
            return (await service.PushAsync(establishmentId, buffer.ToArray(), ct)).ToHttpResult();
        })
        .DisableAntiforgery();

        operations.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager, UserRole.Attendant, UserRole.Kitchen).MapPost("/orders/{orderId:guid}/ready-photo", async (
            Guid orderId,
            HttpRequest request,
            ToNoRango.Application.Orders.OrderPhotoService service,
            CancellationToken cancellationToken) =>
        {
            if (!request.HasFormContentType || (await request.ReadFormAsync(cancellationToken)).Files.GetFile("file") is not { } file)
            {
                return Results.Problem(title: "media.missing", detail: "Tire ou escolha a foto do pedido.", statusCode: StatusCodes.Status400BadRequest);
            }

            if (file.Length > ToNoRango.Application.Media.MediaService.MaxBytes)
            {
                return Results.Problem(title: "media.too_large", detail: "A foto precisa ter até 5 MB.", statusCode: StatusCodes.Status400BadRequest);
            }

            using var buffer = new MemoryStream();
            await file.CopyToAsync(buffer, cancellationToken);
            return (await service.SetReadyPhotoAsync(orderId, buffer.ToArray(), cancellationToken)).ToHttpResult();
        })
        .DisableAntiforgery()
        .WithName("FotoDoPedidoPronto");

        operations.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager, UserRole.Attendant).RequireModule(Modules.Rastreio).MapPost("/orders/{orderId:guid}/tracking", async (
            Guid orderId,
            ToNoRango.Application.Delivery.DeliveryTrackingService service,
            CancellationToken cancellationToken) =>
            (await service.StartAsync(orderId, cancellationToken)).ToHttpResult())
        .WithName("IniciarRastreio");

        operations.MapGroup(string.Empty).RequireRoles(UserRole.Owner, UserRole.Manager, UserRole.Attendant).MapPost("/orders/{orderId:guid}/paid", async (
            Guid orderId,
            OrderService service,
            CancellationToken cancellationToken) =>
        {
            var result = await service.MarkPaidAsync(orderId, cancellationToken);
            return result.ToHttpResult();
        })
        .WithName("MarcarPedidoPago");

        return app;
    }
}
