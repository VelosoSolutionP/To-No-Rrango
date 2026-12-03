using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Marketing;
using ToNoRango.Application.Orders;
using ToNoRango.Domain.Marketing;
using ToNoRango.Infrastructure.Persistence;
using ToNoRango.SharedKernel.Abstractions;

namespace ToNoRango.Infrastructure.Messaging;

/// <summary>
/// Invites back, with the store's coupon, customers who stopped ordering. Only for stores that turned it on,
/// only between 10h and 20h of the store, a few per run and with a daily ceiling.
/// </summary>
public sealed class WinBackWorker(
    IServiceScopeFactory scopes,
    IClock clock,
    ILogger<WinBackWorker> logger) : BackgroundService
{
    private static readonly TimeSpan PollInterval = TimeSpan.FromMinutes(5);
    private const int PerRun = 2;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await Task.Delay(TimeSpan.FromSeconds(75), stoppingToken);

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await RunOnceAsync(stoppingToken);
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                logger.LogError(exception, "Win back invitations failed");
            }

            await Task.Delay(PollInterval, stoppingToken);
        }
    }

    internal async Task RunOnceAsync(CancellationToken cancellationToken)
    {
        using var scope = scopes.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<ToNoRangoDbContext>();
        var service = scope.ServiceProvider.GetRequiredService<WinBackService>();
        var notifier = scope.ServiceProvider.GetRequiredService<OrderNotifier>();
        var stores = scope.ServiceProvider.GetRequiredService<IEstablishmentRepository>();
        var now = clock.UtcNow;

        var enabled = await db.Set<WinBackSettings>().IgnoreQueryFilters()
            .Where(item => item.IsEnabled && item.CouponId != null)
            .ToListAsync(cancellationToken);

        foreach (var settings in enabled)
        {
            var store = await stores.GetByIdAsync(settings.EstablishmentId, cancellationToken);

            if (store is null || !store.IsActive)
            {
                continue;
            }

            var local = TimeZoneInfo.ConvertTime(now, TimeZoneInfo.FindSystemTimeZoneById(store.TimeZone));

            if (local.Hour is < 10 or >= 20)
            {
                continue;
            }

            var coupon = await db.Set<Coupon>().IgnoreQueryFilters()
                .FirstOrDefaultAsync(item => item.Id == settings.CouponId, cancellationToken);

            // A coupon that expired, ran out or was paused stops the invitations.
            if (coupon is null || coupon.CheckUsable(long.MaxValue, now) is not null)
            {
                continue;
            }

            var dayStart = new DateTimeOffset(local.Date, local.Offset).ToUniversalTime();
            var sentToday = await db.Set<WinBackContact>().IgnoreQueryFilters()
                .CountAsync(item => item.EstablishmentId == store.Id && item.LastSentAt >= dayStart, cancellationToken);
            var room = Math.Min(PerRun, WinBackRules.DailyLimit - sentToday);

            if (room <= 0)
            {
                continue;
            }

            foreach (var target in (await service.TargetsAsync(store.Id, settings.InactiveDays, cancellationToken)).Take(room))
            {
                var queued = await notifier.NotifyPhoneAsync(store.TenantId, store.Id, target.Phone,
                    WinBackRules.Invitation(target.CustomerName, store.Name, coupon, notifier.MenuUrl(store.Slug)), cancellationToken);

                // WhatsApp disconnected or notices off: nobody is marked, they are invited when it comes back.
                if (!queued)
                {
                    break;
                }

                var contact = await db.Set<WinBackContact>().IgnoreQueryFilters()
                    .FirstOrDefaultAsync(item => item.EstablishmentId == store.Id && item.PhoneKey == target.PhoneKey, cancellationToken);

                if (contact is null)
                {
                    db.Add(new WinBackContact(store.TenantId, store.Id, target.PhoneKey, now));
                }
                else
                {
                    contact.MarkSent(now);
                }

                await db.SaveChangesAsync(cancellationToken);
            }
        }
    }
}
