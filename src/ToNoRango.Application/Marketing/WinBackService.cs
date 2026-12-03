using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Common;
using ToNoRango.Domain.Marketing;
using ToNoRango.Domain.Orders;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Results;

namespace ToNoRango.Application.Marketing;

public sealed record WinBackRequest(bool IsEnabled, Guid? CouponId, int InactiveDays);

public sealed record WinBackDto(bool IsEnabled, Guid? CouponId, int InactiveDays, int WaitingCount, int DailyLimit);

public sealed class WinBackService(
    IRepository<WinBackSettings> settings,
    IRepository<WinBackContact> contacts,
    IRepository<Coupon> coupons,
    IRepository<Order> orders,
    IEstablishmentRepository establishments,
    IUnitOfWork unitOfWork,
    IClock clock)
{
    private const int OrdersRead = 20000;

    public async Task<Result<WinBackDto>> GetAsync(Guid establishmentId, CancellationToken cancellationToken)
    {
        if (await establishments.GetByIdAsync(establishmentId, cancellationToken) is null)
        {
            return Result<WinBackDto>.Failure(CommonErrors.EstablishmentNotFound);
        }

        var current = await settings.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId, cancellationToken);
        return await ToDtoAsync(establishmentId, current, cancellationToken);
    }

    public Task<Result<WinBackDto>> SaveAsync(Guid establishmentId, WinBackRequest request, CancellationToken cancellationToken) =>
        Guarded.RunAsync<WinBackDto>(async () =>
        {
            var establishment = await establishments.GetByIdAsync(establishmentId, cancellationToken);

            if (establishment is null)
            {
                return Result<WinBackDto>.Failure(CommonErrors.EstablishmentNotFound);
            }

            if (request.CouponId is { } couponId
                && !await coupons.AnyAsync(coupon => coupon.Id == couponId && coupon.EstablishmentId == establishmentId, cancellationToken))
            {
                return Result<WinBackDto>.Failure(AppErrors.NotFound("coupon.not_found", "Cupom não encontrado."));
            }

            var current = await settings.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId, cancellationToken);

            if (current is null)
            {
                current = new WinBackSettings(establishment.TenantId, establishmentId);
                current.Update(request.IsEnabled, request.CouponId, request.InactiveDays);
                settings.Add(current);
            }
            else
            {
                current.Update(request.IsEnabled, request.CouponId, request.InactiveDays);
            }

            await unitOfWork.SaveChangesAsync(cancellationToken);
            return await ToDtoAsync(establishmentId, current, cancellationToken);
        });

    /// <summary>Who would be invited now for this store.</summary>
    public async Task<IReadOnlyList<WinBackTarget>> TargetsAsync(Guid establishmentId, int inactiveDays, CancellationToken cancellationToken)
    {
        var now = clock.UtcNow;
        var since = now.AddDays(-WinBackRules.ForgetAfterDays);
        var past = await orders.ListAsync(
            order => order.EstablishmentId == establishmentId && order.CreatedAt >= since && order.Status != OrderStatus.Cancelled,
            order => order.CreatedAt,
            cancellationToken,
            descending: true,
            take: OrdersRead);
        var known = await contacts.ListAsync(
            contact => contact.EstablishmentId == establishmentId,
            contact => contact.LastSentAt,
            cancellationToken,
            descending: true,
            take: OrdersRead);

        return WinBackRules.Select(past.Select(order => new PastOrder(order.CustomerPhone, order.CustomerName, order.CreatedAt)), known, inactiveDays, now);
    }

    private async Task<WinBackDto> ToDtoAsync(Guid establishmentId, WinBackSettings? current, CancellationToken cancellationToken)
    {
        var days = current?.InactiveDays ?? 30;
        var waiting = (await TargetsAsync(establishmentId, days, cancellationToken)).Count;
        return new WinBackDto(current?.IsEnabled ?? false, current?.CouponId, days, waiting, WinBackRules.DailyLimit);
    }
}
