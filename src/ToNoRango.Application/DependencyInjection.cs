using Microsoft.Extensions.DependencyInjection;
using ToNoRango.Application.Catalog;
using ToNoRango.Application.Contracts;
using ToNoRango.Application.Delivery;
using ToNoRango.Application.Establishments;
using ToNoRango.Application.Finance;
using ToNoRango.Application.Fiscal;
using ToNoRango.Application.Identity;
using ToNoRango.Application.Inventory;
using ToNoRango.Application.Media;
using ToNoRango.Application.Messaging;
using ToNoRango.Application.Orders;
using ToNoRango.Application.Parties;
using ToNoRango.Application.Payments;
using ToNoRango.Application.Zest;

namespace ToNoRango.Application;

public static class DependencyInjection
{
    public static IServiceCollection AddApplication(this IServiceCollection services)
    {
        services.AddScoped<EstablishmentService>();
        services.AddScoped<MenuService>();
        services.AddScoped<OrderService>();
        services.AddScoped<OrderLifecycle>();
        services.AddScoped<OrderNotifier>();
        services.AddSingleton<ContractAccessService>();
        services.AddScoped<ContractService>();
        services.AddScoped<Abstractions.IModuleAccess>(provider => provider.GetRequiredService<ContractService>());
        services.AddScoped<AuthService>();
        services.AddScoped<VelosoIdService>();
        services.AddScoped<DeliveryService>();
        services.AddScoped<CourierService>();
        services.AddScoped<DeliveryTrackingService>();
        services.AddScoped<ToNoRango.Application.Orders.IDeliveryDispatcher>(provider => provider.GetRequiredService<DeliveryTrackingService>());
        services.AddScoped<PaymentService>();
        services.AddScoped<PartyService>();
        services.AddScoped<InventoryService>();
        services.AddScoped<FinanceService>();
        services.AddScoped<ToNoRango.Application.Pdv.PdvService>();
        services.AddScoped<ToNoRango.Application.Fiscal.DfeService>();
        services.AddScoped<ToNoRango.Application.Fiscal.ReceivedNotesService>();
        services.AddScoped<ToNoRango.Application.Fiscal.AccountantPackageService>();
        services.AddScoped<ToNoRango.Application.Fiscal.AccountingService>();
        services.AddScoped<ToNoRango.Application.Fiscal.FiscalReviewService>();
        services.AddScoped<ToNoRango.Application.Zest.ZestConnectorService>();
        services.AddScoped<ToNoRango.Application.Zest.ZestHotelService>();
        services.AddScoped<ToNoRango.Application.Feedback.RatingService>();
        services.AddScoped<ToNoRango.Application.Marketing.CouponService>();
        services.AddScoped<ToNoRango.Application.Marketing.CartDraftService>();
        services.AddScoped<ToNoRango.Application.Marketing.WinBackService>();
        services.AddScoped<ToNoRango.Application.Marketing.CashbackService>();
        services.AddScoped<ToNoRango.Application.Orders.DeliveryEstimateService>();
        services.AddScoped<ToNoRango.Application.Orders.OrderPhotoService>();
        services.AddSingleton<ToNoRango.Application.Orders.KitchenFrames>();
        services.AddScoped<ToNoRango.Application.Inventory.QuotationService>();
        services.AddScoped<ToNoRango.Application.Orders.KitchenCameraService>();
        services.AddScoped<NfeImportService>();
        services.AddScoped<FiscalService>();
        services.AddScoped<FiscalNoteSource>();
        services.AddScoped<FiscalBooksService>();
        services.AddScoped<FiscalAuditService>();
        services.AddScoped<FiscalApiKeyService>();
        services.AddScoped<FiscalApiService>();
        services.AddScoped<FiscalWebhookService>();
        services.AddScoped<AccountantPortalService>();
        services.AddScoped<AccountantDeskService>();
        services.AddScoped<NfseService>();
        services.AddScoped<Integrations.IntegrationHubService>();
        services.AddScoped<ZestService>();
        services.AddScoped<ZestSalesService>();
        services.AddScoped<MediaService>();
        services.AddScoped<PhotoSearchService>();
        services.AddScoped<Catalog.GtinService>();
        services.AddSingleton<Catalog.GtinImportQueue>();
        services.AddScoped<WhatsAppService>();

        return services;
    }
}
