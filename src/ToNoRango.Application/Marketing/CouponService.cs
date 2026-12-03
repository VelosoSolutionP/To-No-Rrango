using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Common;
using ToNoRango.Domain.Marketing;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Results;

namespace ToNoRango.Application.Marketing;

public sealed record CouponRequest(
    string Code,
    string? Description,
    CouponKind Kind,
    long Value,
    long MinimumOrderInCents = 0,
    int? MaxUses = null,
    DateTimeOffset? ValidUntil = null,
    bool IsActive = true,
    bool FirstOrderOnly = false);

public sealed record CouponDto(
    Guid Id,
    string Code,
    string? Description,
    CouponKind Kind,
    long Value,
    long MinimumOrderInCents,
    int? MaxUses,
    int UsedCount,
    DateTimeOffset? ValidUntil,
    bool IsActive,
    bool FirstOrderOnly)
{
    public static CouponDto From(Coupon coupon) => new(
        coupon.Id, coupon.Code, coupon.Description, coupon.Kind, coupon.Value, coupon.MinimumOrderInCents,
        coupon.MaxUses, coupon.UsedCount, coupon.ValidUntil, coupon.IsActive, coupon.FirstOrderOnly);
}

/// <summary>What the customer sees when trying a code in the cart.</summary>
public sealed record CouponCheckDto(string Code, long DiscountInCents, string Label, bool FreeDelivery = false);

public sealed class CouponService(
    IRepository<Coupon> coupons,
    IEstablishmentRepository establishments,
    IRepository<Domain.Orders.Order> orders,
    IUnitOfWork unitOfWork,
    IClock clock)
{
    public async Task<IReadOnlyList<CouponDto>> ListAsync(Guid establishmentId, CancellationToken cancellationToken) =>
        (await coupons.ListAsync(coupon => coupon.EstablishmentId == establishmentId, coupon => coupon.CreatedAt, cancellationToken, descending: true))
        .Select(CouponDto.From).ToList();

    public Task<Result<CouponDto>> SaveAsync(Guid establishmentId, Guid? couponId, CouponRequest request, CancellationToken cancellationToken) =>
        Guarded.RunAsync<CouponDto>(async () =>
        {
            var establishment = await establishments.GetByIdAsync(establishmentId, cancellationToken);

            if (establishment is null)
            {
                return Result<CouponDto>.Failure(AppErrors.NotFound("establishment.not_found", "Estabelecimento não encontrado."));
            }

            var code = Coupon.NormalizeCode(request.Code);
            var clash = await coupons.FirstOrDefaultAsync(
                coupon => coupon.EstablishmentId == establishmentId && coupon.Code == code && coupon.Id != (couponId ?? Guid.Empty), cancellationToken);

            if (clash is not null)
            {
                return Result<CouponDto>.Failure(AppErrors.Conflict("coupon.duplicate", "Já existe um cupom com este código."));
            }

            Coupon coupon;

            if (couponId is { } id)
            {
                var existing = await coupons.FindAsync(id, cancellationToken);

                if (existing is null || existing.EstablishmentId != establishmentId)
                {
                    return Result<CouponDto>.Failure(AppErrors.NotFound("coupon.not_found", "Cupom não encontrado."));
                }

                coupon = existing;
                coupon.Update(request.Code, request.Description, request.Kind, request.Value, request.MinimumOrderInCents, request.MaxUses, request.ValidUntil);
            }
            else
            {
                coupon = new Coupon(establishment.TenantId, establishmentId, request.Code, request.Kind, request.Value, clock.UtcNow);
                coupon.Update(request.Code, request.Description, request.Kind, request.Value, request.MinimumOrderInCents, request.MaxUses, request.ValidUntil);
                coupons.Add(coupon);
            }

            coupon.SetActive(request.IsActive);
            coupon.SetFirstOrderOnly(request.FirstOrderOnly);
            await unitOfWork.SaveChangesAsync(cancellationToken);
            return CouponDto.From(coupon);
        });

    public async Task<Result<bool>> DeleteAsync(Guid establishmentId, Guid couponId, CancellationToken cancellationToken)
    {
        var coupon = await coupons.FindAsync(couponId, cancellationToken);

        if (coupon is null || coupon.EstablishmentId != establishmentId)
        {
            return Result<bool>.Failure(AppErrors.NotFound("coupon.not_found", "Cupom não encontrado."));
        }

        coupons.Remove(coupon);
        await unitOfWork.SaveChangesAsync(cancellationToken);
        return true;
    }

    /// <summary>Finds and validates a code for a cart. Used by the cart preview and, again, when the order is created.</summary>
    public async Task<Result<(Coupon Coupon, long DiscountInCents)>> ResolveAsync(
        Guid establishmentId, string? code, long subtotalInCents, CancellationToken cancellationToken, string? phone = null)
    {
        var normalized = Coupon.NormalizeCode(code);
        var coupon = normalized.Length == 0
            ? null
            : await coupons.FirstOrDefaultAsync(candidate => candidate.EstablishmentId == establishmentId && candidate.Code == normalized, cancellationToken);

        if (coupon is null)
        {
            return Result<(Coupon, long)>.Failure(AppErrors.Validation("Cupom não encontrado. Confira o código."));
        }

        if (coupon.CheckUsable(subtotalInCents, clock.UtcNow) is { } reason)
        {
            return Result<(Coupon, long)>.Failure(AppErrors.Validation(reason));
        }

        if (coupon.FirstOrderOnly && Domain.Common.PhoneNumber.Digits(phone).Length >= 10)
        {
            var key = Domain.Common.PhoneNumber.Key(phone);

            if (await orders.AnyAsync(
                    order => order.EstablishmentId == establishmentId && order.CustomerPhoneKey == key && order.Status != Domain.Orders.OrderStatus.Cancelled,
                    cancellationToken))
            {
                return Result<(Coupon, long)>.Failure(AppErrors.Validation("Este cupom vale só na primeira compra."));
            }
        }

        return (coupon, coupon.DiscountFor(subtotalInCents));
    }

    public async Task<Result<CouponCheckDto>> CheckAsync(string slug, string? code, long subtotalInCents, CancellationToken cancellationToken, string? phone = null)
    {
        var establishment = await establishments.GetBySlugAsync(slug, cancellationToken);

        if (establishment is null)
        {
            return Result<CouponCheckDto>.Failure(AppErrors.NotFound("establishment.not_found", "Estabelecimento não encontrado."));
        }

        var resolved = await ResolveAsync(establishment.Id, code, subtotalInCents, cancellationToken, phone);

        return resolved.IsFailure
            ? Result<CouponCheckDto>.Failure(resolved.Error)
            : new CouponCheckDto(
                resolved.Value.Coupon.Code,
                resolved.Value.DiscountInCents,
                $"Cupom {resolved.Value.Coupon.Code}{(resolved.Value.Coupon.FirstOrderOnly ? " (primeira compra)" : string.Empty)}",
                resolved.Value.Coupon.Kind == CouponKind.FreeDelivery);
    }
}
