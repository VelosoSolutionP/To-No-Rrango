using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Contracts;
using ToNoRango.Domain.Finance;
using ToNoRango.Domain.Inventory;
using ToNoRango.Domain.Messaging;
using ToNoRango.Domain.Orders;
using ToNoRango.SharedKernel.Abstractions;

namespace ToNoRango.Application.Orders;

/// <summary>What happens when a delivery order leaves the store: tracking link and the delivery sent to the courier.</summary>
public interface IDeliveryDispatcher
{
    Task DispatchAsync(Order order, CancellationToken cancellationToken);
}

/// <summary>
/// Everything that must happen with a status or payment change. Callers run it inside one
/// transaction, so stock, finance and the outgoing notification commit together with the order.
/// </summary>
public sealed class OrderLifecycle(
    IRepository<RecipeLine> recipes,
    IRepository<StockItem> stockItems,
    IRepository<StockMovement> movements,
    IStockStore stock,
    IRepository<FinancialEntry> entries,
    OrderNotifier notifier,
    IClock clock,
    IDeliveryDispatcher? dispatcher = null,
    Marketing.CashbackService? cashback = null)
{
    public async Task ChangeStatusAsync(
        Order order,
        OrderStatus target,
        string? changedBy,
        string? reason,
        CancellationToken cancellationToken)
    {
        var now = clock.UtcNow;
        order.ChangeStatus(target, changedBy, reason, now);

        if (target == OrderStatus.Confirmed)
        {
            await DeductStockAsync(order, changedBy, now, cancellationToken);
        }

        if (target == OrderStatus.Cancelled && order.StockDeductedAt is not null)
        {
            await RestoreStockAsync(order, changedBy, now, cancellationToken);
        }

        // The order left the store: the courier gets the delivery and the customer gets the tracking, with no manual step.
        if (target == OrderStatus.OutForDelivery && order.FulfillmentType == FulfillmentType.Delivery && dispatcher is not null)
        {
            await dispatcher.DispatchAsync(order, cancellationToken);
        }

        if (target == OrderStatus.Delivered
            && order.PaymentMethod is PaymentMethod.Cash or PaymentMethod.CardOnDelivery
            && order.PaymentStatus == PaymentStatus.Pending)
        {
            await MarkPaidAsync(order, cancellationToken);
        }

        await notifier.NotifyStatusAsync(order, cancellationToken);

        if (cashback is not null && target == OrderStatus.Delivered)
        {
            await cashback.OnDeliveredAsync(order, cancellationToken);
        }

        if (cashback is not null && target == OrderStatus.Cancelled)
        {
            await cashback.OnUndoneAsync(order, cancellationToken);
        }
    }

    public async Task MarkPaidAsync(Order order, CancellationToken cancellationToken)
    {
        if (order.PaymentStatus == PaymentStatus.Paid)
        {
            return;
        }

        var now = clock.UtcNow;
        order.SetPaymentStatus(PaymentStatus.Paid, now);

        // Pix/online paid: the customer is thanked and the order waits for a person at the store to release it.
        // Nothing is confirmed here on purpose: the store decides when the order goes on (and to the courier).
        if (order.Status is OrderStatus.Pending or OrderStatus.Confirmed or OrderStatus.Preparing or OrderStatus.Ready
            && order.PaymentMethod is PaymentMethod.Pix or PaymentMethod.Online)
        {
            await notifier.NotifyPaymentAsync(order, cancellationToken);
        }

        var alreadyPosted = await entries.AnyAsync(
            entry => entry.Source == FinancialSource.Order && entry.SourceId == order.Id,
            cancellationToken);

        if (alreadyPosted || order.TotalInCents <= 0)
        {
            return;
        }

        var entry = new FinancialEntry(
            order.TenantId,
            order.EstablishmentId,
            FinancialType.Receivable,
            FinancialSource.Order,
            order.Id,
            "Vendas",
            $"Pedido {order.Code}",
            order.TotalInCents,
            DateOnly.FromDateTime(now.UtcDateTime),
            now);
        entry.Settle(now);
        entries.Add(entry);
    }

    public async Task MarkRefundedAsync(Order order, CancellationToken cancellationToken)
    {
        order.SetPaymentStatus(PaymentStatus.Refunded, clock.UtcNow);

        if (cashback is not null)
        {
            await cashback.OnUndoneAsync(order, cancellationToken);
        }

        var entry = await entries.FirstOrDefaultAsync(
            item => item.Source == FinancialSource.Order && item.SourceId == order.Id,
            cancellationToken);

        entry?.Cancel();
    }

    private async Task DeductStockAsync(Order order, string? changedBy, DateTimeOffset now, CancellationToken cancellationToken)
    {
        if (order.StockDeductedAt is not null)
        {
            return;
        }

        // Sem ficha técnica nada sai do estoque e o pedido continua sem baixa, como antes.
        if (await DeductItemsAsync(order, order.Items, changedBy, now, cancellationToken))
        {
            order.MarkStockDeducted(now);
        }
    }

    /// <summary>
    /// Items added after the order was confirmed: the stock of the rest already left, so only these go.
    /// Before confirmation nothing happens here; the confirmation takes the whole order.
    /// </summary>
    public Task DeductExtraItemsAsync(Order order, IReadOnlyCollection<OrderItem> added, string? changedBy, CancellationToken cancellationToken) =>
        order.StockDeductedAt is null ? Task.CompletedTask : DeductItemsAsync(order, added, changedBy, clock.UtcNow, cancellationToken);

    private async Task<bool> DeductItemsAsync(Order order, IReadOnlyCollection<OrderItem> items, string? changedBy, DateTimeOffset now, CancellationToken cancellationToken)
    {
        var menuItemIds = items.Select(item => item.MenuItemId).Distinct().ToList();
        var lines = await recipes.ListAsync(line => menuItemIds.Contains(line.MenuItemId), line => line.Id, cancellationToken, take: 2000);

        var totals = items
            .SelectMany(item => lines
                .Where(line => line.MenuItemId == item.MenuItemId)
                .Select(line => (line.StockItemId, Quantity: line.Quantity * item.Quantity)))
            .GroupBy(entry => entry.StockItemId)
            .ToDictionary(group => group.Key, group => group.Sum(entry => entry.Quantity));

        if (totals.Count == 0)
        {
            return false;
        }

        var stockIds = totals.Keys.ToList();
        var costs = (await stockItems.ListAsync(item => stockIds.Contains(item.Id), item => item.Id, cancellationToken, take: 2000))
            .ToDictionary(item => item.Id, item => item.AverageCostInCents);

        foreach (var (stockItemId, quantity) in totals)
        {
            await stock.ApplyDeltaAsync(stockItemId, -quantity, now, cancellationToken);
            movements.Add(new StockMovement(
                order.TenantId,
                order.EstablishmentId,
                stockItemId,
                StockMovementType.SaleDeduction,
                -quantity,
                costs.GetValueOrDefault(stockItemId),
                order.Id,
                null,
                $"Pedido {order.Code}",
                changedBy,
                now));
        }

        return true;
    }

    private async Task RestoreStockAsync(Order order, string? changedBy, DateTimeOffset now, CancellationToken cancellationToken)
    {
        var deductions = await movements.ListAsync(
            movement => movement.OrderId == order.Id && movement.Type == StockMovementType.SaleDeduction,
            movement => movement.Id,
            cancellationToken,
            take: 2000);

        foreach (var deduction in deductions)
        {
            await stock.ApplyDeltaAsync(deduction.StockItemId, -deduction.Quantity, now, cancellationToken);
            movements.Add(new StockMovement(
                order.TenantId,
                order.EstablishmentId,
                deduction.StockItemId,
                StockMovementType.SaleReversal,
                -deduction.Quantity,
                deduction.UnitCostInCents,
                order.Id,
                null,
                $"Cancelamento do pedido {order.Code}",
                changedBy,
                now));
        }

        order.MarkStockRestored();
    }
}

public sealed class OrderNotifier(
    IRepository<WhatsAppSettings> settings,
    IRepository<OutboundMessage> outbox,
    IWhatsAppSender sender,
    IModuleAccess modules,
    IAppUrls urls,
    IClock clock)
{
    public Task NotifyStatusAsync(Order order, CancellationToken cancellationToken) =>
        NotifyAsync(order, OrderMessages.For(order, urls.TrackingUrl(order.Code)), cancellationToken);

    /// <summary>Queues a message to the customer through the store's WhatsApp, when it is connected and allowed to notify.</summary>
    public Task NotifyAsync(Order order, string text, CancellationToken cancellationToken) =>
        NotifyPhoneAsync(order.TenantId, order.EstablishmentId, order.CustomerPhone, text, cancellationToken);

    public async Task<bool> NotifyPhoneAsync(Guid tenantId, Guid establishmentId, string phone, string text, CancellationToken cancellationToken)
    {
        // Counter sales without a phone have nobody to tell.
        if (!sender.IsConfigured || Domain.Common.PhoneNumber.Digits(phone).Length < 10)
        {
            return false;
        }

        var current = await settings.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId, cancellationToken);

        if (current is not { IsReady: true, NotifyOrderStatus: true }
            || !await modules.IsAllowedAsync(tenantId, Modules.WhatsApp, cancellationToken))
        {
            return false;
        }

        outbox.Add(new OutboundMessage(tenantId, establishmentId, phone, text, clock.UtcNow));
        return true;
    }

    public string MenuUrl(string slug) => urls.MenuUrl(slug);

    public string ResumeUrl(string slug, Guid draftId) => $"{urls.MenuUrl(slug)}?retomar={draftId}";

    /// <summary>Thanks the customer for the payment. The order is now with the store, which releases it for delivery.</summary>
    public Task NotifyPaymentAsync(Order order, CancellationToken cancellationToken) =>
        NotifyAsync(
            order,
            $"Pagamento confirmado ✅ Obrigado! Recebemos R$ {(order.TotalInCents / 100m):0.00}.".Replace('.', ',')
            + $"\nSeu pedido {order.Code} já está com a loja, que vai liberar para a entrega. Você recebe o aviso quando sair.\nAcompanhe: {urls.TrackingUrl(order.Code)}",
            cancellationToken);

    public string TrackingUrl(Order order) => urls.TrackingUrl(order.Code);
}

public static class OrderMessages
{
    public static string StatusLabel(OrderStatus status) => status switch
    {
        OrderStatus.Pending => "recebido, aguardando confirmação",
        OrderStatus.Confirmed => "confirmado",
        OrderStatus.Preparing => "em preparo",
        OrderStatus.Ready => "pronto",
        OrderStatus.OutForDelivery => "saiu para entrega",
        OrderStatus.Delivered => "entregue",
        OrderStatus.Cancelled => "cancelado",
        _ => "em andamento"
    };

    public static string For(Order order, string trackingUrl)
    {
        var headline = order.Status switch
        {
            OrderStatus.Pending => $"Recebemos seu pedido {order.Code}!",
            OrderStatus.Confirmed => $"Seu pedido {order.Code} foi confirmado.",
            OrderStatus.Preparing => $"Seu pedido {order.Code} já está em preparo.",
            OrderStatus.Ready when order.FulfillmentType == FulfillmentType.Pickup => $"Seu pedido {order.Code} está pronto para retirada.",
            OrderStatus.Ready => $"Seu pedido {order.Code} está pronto.",
            OrderStatus.OutForDelivery => $"Seu pedido {order.Code} saiu para entrega.",
            OrderStatus.Delivered => $"Pedido {order.Code} entregue. Bom apetite!",
            OrderStatus.Cancelled => $"Seu pedido {order.Code} foi cancelado. Motivo: {order.CancelReason}",
            _ => $"Seu pedido {order.Code} foi atualizado."
        };

        return $"{headline}\nAcompanhe: {trackingUrl}";
    }
}
