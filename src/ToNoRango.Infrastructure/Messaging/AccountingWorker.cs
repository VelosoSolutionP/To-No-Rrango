using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Fiscal;
using ToNoRango.Domain.Fiscal;
using ToNoRango.Infrastructure.Persistence;
using ToNoRango.SharedKernel.Abstractions;

namespace ToNoRango.Infrastructure.Messaging;

/// <summary>Sends the previous month to the accountant on the day the store chose. Only for stores that turned it on.</summary>
public sealed class AccountingWorker(IServiceScopeFactory scopes, IClock clock, ILogger<AccountingWorker> logger) : BackgroundService
{
    private static readonly TimeSpan PollInterval = TimeSpan.FromMinutes(30);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await Task.Delay(TimeSpan.FromSeconds(90), stoppingToken);

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await RunOnceAsync(stoppingToken);
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                logger.LogError(exception, "The monthly accounting delivery failed");
            }

            await Task.Delay(PollInterval, stoppingToken);
        }
    }

    internal async Task RunOnceAsync(CancellationToken cancellationToken)
    {
        List<AccountingContact> enabled;

        using (var scope = scopes.CreateScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<ToNoRangoDbContext>();
            enabled = await db.Set<AccountingContact>().IgnoreQueryFilters().AsNoTracking().Where(item => item.MonthlyDelivery).ToListAsync(cancellationToken);
        }

        foreach (var contact in enabled)
        {
            // One scope per store: a failure in one never leaves changes pending for the next.
            using var scope = scopes.CreateScope();
            var store = await scope.ServiceProvider.GetRequiredService<IEstablishmentRepository>().GetByIdAsync(contact.EstablishmentId, cancellationToken);

            if (store is not { IsActive: true })
            {
                continue;
            }

            var now = clock.UtcNow;
            var local = TimeZoneInfo.ConvertTime(now, TimeZoneInfo.FindSystemTimeZoneById(store.TimeZone));

            if (!AccountingRules.IsDue(contact, local, now))
            {
                continue;
            }

            var result = await scope.ServiceProvider.GetRequiredService<AccountingService>().SendAsync(store.Id, cancellationToken);

            if (result.IsFailure)
            {
                logger.LogWarning("Accounting delivery of store {Store} failed: {Reason}", store.Id, result.Error.Description);
            }
        }
    }
}
