using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Orders;
using ToNoRango.Application.Zest;
using ToNoRango.Domain.Common;
using ToNoRango.Domain.Messaging;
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
        await RemindAbandonedCartsAsync(db, notifier, stores, now, cancellationToken);
        await RemindColdConversationsAsync(db, notifier, scope.ServiceProvider.GetRequiredService<ZestSalesService>(), stores, now, cancellationToken);
    }

    /// <summary>A sale left in the middle of the chat: one nudge that repeats the question where it stopped.</summary>
    private static async Task RemindColdConversationsAsync(
        ToNoRangoDbContext db, OrderNotifier notifier, ZestSalesService sales, IEstablishmentRepository stores, DateTimeOffset now, CancellationToken cancellationToken)
    {
        var from = now - Conversation.RecoveryUntil;
        var until = now - Conversation.RecoveryAfter;
        var candidates = await db.Set<Conversation>()
            .IgnoreQueryFilters()
            .Where(item => item.SalesState != null && item.LastMessageAt >= from && item.LastMessageAt <= until)
            .OrderBy(item => item.LastMessageAt)
            .Take(50)
            .ToListAsync(cancellationToken);

        foreach (var conversation in candidates.Where(item => item.NeedsRecoveryReminder(now)))
        {
            var state = sales.Restore(conversation.SalesState);
            var autoReply = await db.Set<WhatsAppSettings>().IgnoreQueryFilters()
                .AnyAsync(item => item.EstablishmentId == conversation.EstablishmentId && item.AutoReply, cancellationToken);

            // Only someone who had already chosen something, and only while the bot can carry on with the answer.
            if (!autoReply || (state.Cart.Count == 0 && state.PendingItemId is null))
            {
                continue;
            }

            // The customer may have closed the same order on the menu in the meantime.
            var since = conversation.LastMessageAt.AddHours(-1);
            var phones = await db.Set<Order>().IgnoreQueryFilters()
                .Where(order => order.EstablishmentId == conversation.EstablishmentId && order.CreatedAt >= since)
                .Select(order => order.CustomerPhone)
                .ToListAsync(cancellationToken);
            var question = await db.Set<ConversationMessage>().IgnoreQueryFilters()
                .Where(message => message.ConversationId == conversation.Id && message.Author == MessageAuthor.Zest)
                .OrderByDescending(message => message.CreatedAt)
                .Select(message => message.Text)
                .FirstOrDefaultAsync(cancellationToken);

            if (question is not null && !phones.Any(phone => PhoneNumber.Key(phone) == conversation.PhoneKey))
            {
                var store = await stores.GetByIdAsync(conversation.EstablishmentId, cancellationToken);
                var text = ColdConversationMessage(conversation.CustomerName, store?.Name, question);

                if (await notifier.NotifyPhoneAsync(conversation.TenantId, conversation.EstablishmentId, conversation.Phone, text, cancellationToken))
                {
                    db.Add(new ConversationMessage(conversation.TenantId, conversation.EstablishmentId, conversation.Id,
                        MessageDirection.Outbound, MessageAuthor.System, text, null, now));
                }
            }

            conversation.MarkRecoveryReminder(now);
        }

        await db.SaveChangesAsync(cancellationToken);
    }

    internal static string ColdConversationMessage(string? customerName, string? storeName, string question)
    {
        var name = customerName?.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
        var last = question.Length > 1500 ? question[..1500] + "…" : question;

        return $"Oi{(name is null ? string.Empty : $", {name}")}! Seu pedido{(storeName is null ? string.Empty : $" no {storeName}")} ficou pela metade 😊\n"
            + $"Paramos aqui, é só responder:\n\n{last}";
    }

    /// <summary>Carts left at checkout: one reminder, with a link that puts the cart back as it was.</summary>
    private static async Task RemindAbandonedCartsAsync(
        ToNoRangoDbContext db, OrderNotifier notifier, IEstablishmentRepository stores, DateTimeOffset now, CancellationToken cancellationToken)
    {
        // Personal data is not kept for long: a cart older than a week is gone.
        await db.Set<Domain.Marketing.CartDraft>().IgnoreQueryFilters()
            .Where(draft => draft.UpdatedAt < now - TimeSpan.FromDays(7))
            .ExecuteDeleteAsync(cancellationToken);

        var drafts = await db.Set<Domain.Marketing.CartDraft>()
            .IgnoreQueryFilters()
            .Where(draft => draft.ReminderAt == null
                && draft.UpdatedAt >= now - Domain.Marketing.CartDraft.RemindUntil
                && draft.UpdatedAt <= now - Domain.Marketing.CartDraft.RemindAfter)
            .OrderBy(draft => draft.UpdatedAt)
            .Take(50)
            .ToListAsync(cancellationToken);

        foreach (var draft in drafts.Where(draft => draft.NeedsReminder(now)))
        {
            var store = await stores.GetByIdAsync(draft.EstablishmentId, cancellationToken);

            if (store is not null)
            {
                var name = draft.CustomerName.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? "tudo bem";
                await notifier.NotifyPhoneAsync(draft.TenantId, draft.EstablishmentId, draft.Phone,
                    $"Oi, {name}! Você deixou um pedido pela metade no {store.Name} 😊\n{draft.Summary}\n"
                    + $"Retome de onde parou, seu carrinho está guardado: {notifier.ResumeUrl(store.Slug, draft.Id)}\n"
                    + "Se não quiser mais, é só ignorar esta mensagem.", cancellationToken);
            }

            draft.MarkReminded(now);
        }

        await db.SaveChangesAsync(cancellationToken);
    }

    internal static string RecoveryMessage(string firstName, string? storeName, Order order, string url) => $"Oi, {firstName}! Seu pedido {order.Code}{(storeName is null ? string.Empty : $" no {storeName}")} está guardado, só falta o pagamento 😊\n"
            + $"Finalize em 1 minuto: {url}\n"
            + "Se não quiser mais, é só ignorar esta mensagem.";
}
