using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Common;
using ToNoRango.Application.Delivery;
using ToNoRango.Domain.Establishments;
using ToNoRango.Domain.Orders;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Results;

namespace ToNoRango.Application.Orders;

public sealed record StoreEstimateDto(TimeEstimate? Delivery, TimeEstimate? Pickup);

public sealed class DeliveryEstimateService(
    IRepository<Order> orders,
    IEstablishmentRepository establishments,
    DeliveryService delivery,
    IClock clock)
{
    private const int Sample = 200;

    public async Task<Result<StoreEstimateDto>> BySlugAsync(string slug, string? district, CancellationToken cancellationToken)
    {
        var establishment = await establishments.GetBySlugAsync(slug, cancellationToken);

        return establishment is null
            ? Result<StoreEstimateDto>.Failure(CommonErrors.EstablishmentNotFound)
            : new StoreEstimateDto(
                await ForAsync(establishment, FulfillmentType.Delivery, district, cancellationToken),
                await ForAsync(establishment, FulfillmentType.Pickup, null, cancellationToken));
    }

    /// <summary>Real history first; the minutes typed in the delivery district only while there is little of it.</summary>
    public async Task<TimeEstimate?> ForAsync(Establishment establishment, FulfillmentType type, string? district, CancellationToken cancellationToken)
    {
        if (type == FulfillmentType.DineIn)
        {
            return null;
        }

        var since = clock.UtcNow.AddDays(-30);
        var delivering = type == FulfillmentType.Delivery;
        var past = await orders.ListAsync(
            order => order.EstablishmentId == establishment.Id && order.FulfillmentType == type && order.CreatedAt >= since
                && order.ScheduledFor == null && order.Status != OrderStatus.Cancelled
                && (delivering ? order.DeliveredAt != null : order.ReadyAt != null),
            order => order.CreatedAt,
            cancellationToken,
            descending: true,
            take: Sample);
        var history = DeliveryEstimator.FromDurations(past.Select(order => ((delivering ? order.DeliveredAt : order.ReadyAt)!.Value - order.CreatedAt).TotalMinutes));

        if (history is not null || !delivering || string.IsNullOrWhiteSpace(district))
        {
            return history;
        }

        var quote = await delivery.QuoteAsync(establishment, district, cancellationToken);

        return quote.IsSuccess && quote.Value.EstimatedMinutes is { } minutes and > 0 ? DeliveryEstimator.FromZone(minutes) : null;
    }
}
