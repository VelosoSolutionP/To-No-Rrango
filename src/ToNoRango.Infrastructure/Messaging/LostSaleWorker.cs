using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Orders;
using ToNoRango.Domain.Orders;
using ToNoRango.Infrastructure.Persistence;
using ToNoRango.SharedKernel.Abstractions;

namespace ToNoRango.Infrastructure.Messaging;

/// <summary>
/// Recovers lost sales: a customer who made a Pix or card order and did not pay gets one WhatsApp reminder
/// with the link to pay. Only the store's own connected WhatsApp is used, and each order is reminded once.
/// </summary>
public sealed class LostSaleWorker(
    IServiceScopeFactory scopes,
    IClock clock,
    ILogger<LostSaleWorker> logger) : BackgroundService
{
    private static readonly TimeSpan PollInterval = TimeSpan.FromMinutes(1);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await Task.Delay(TimeSpan.FromSeconds(45), stoppingToken);

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await RunOnceAsync(stoppingToken);
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                logger.LogError(exception, "Lost sale recovery failed");
            }

            await Task.Delay(PollInterval, stoppingToken);
        }
    }

    internal async Task RunOnceAsync(CancellationToken cancellationToken)
    {
        using var scope = scopes.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<ToNoRangoDbContext>();
        var notifier = scope.ServiceProvider.GetRequiredService<OrderNotifier>();
        var stores = scope.ServiceProvider.GetRequiredService<IEstablishmentRepository>();
        var now = clock.UtcNow;
        var from = now - Order.RecoveryUntil;
        var until = now - Order.RecoveryAfter;

        var candidates = await db.Set<Order>()
            .IgnoreQueryFilters()
            .Where(order => order.Status == OrderStatus.Pending
                && order.PaymentStatus == PaymentStatus.Pending
                && order.RecoveryReminderAt == null
                && order.CreatedAt >= from
                && order.CreatedAt <= until)
            .OrderBy(order => order.CreatedAt)
            .Take(50)
            .ToListAsync(cancellationToken);

        foreach (var order in candidates.Where(order => order.NeedsRecoveryReminder(now)))
        {
            var store = await stores.GetByIdAsync(order.EstablishmentId, cancellationToken);
            var name = order.CustomerName.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? "tudo bem";

            await notifier.NotifyAsync(order, RecoveryMessage(name, store?.Name, order, notifier.TrackingUrl(order)), cancellationToken);
            order.MarkRecoveryReminder(now);
        }

        await db.SaveChangesAsync(cancellationToken);
    }

    internal static string RecoveryMessage(string firstName, string? storeName, Order order, string url) => $"Oi, {firstName}! Seu pedido {order.Code}{(storeName is null ? string.Empty : $" no {storeName}")} está guardado, só falta o pagamento 😊\n"
            + $"Finalize em 1 minuto: {url}\n"
            + "Se não quiser mais, é só ignorar esta mensagem.";
}
