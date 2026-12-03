using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Primitives;

namespace ToNoRango.Domain.Marketing;

public enum CouponKind
{
    Percent = 1,
    Fixed = 2,
    FreeDelivery = 3
}

/// <summary>
/// A discount code the store gives to its own customers. The discount never passes the value of the products,
/// and a code can be limited by minimum order, validity and number of uses.
/// </summary>
public sealed class Coupon : AggregateRoot
{
    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public string Code { get; private set; } = string.Empty;
    public string? Description { get; private set; }
    public CouponKind Kind { get; private set; }

    /// <summary>Percent (1 to 100) or amount in cents, depending on the kind.</summary>
    public long Value { get; private set; }
    public long MinimumOrderInCents { get; private set; }
    public int? MaxUses { get; private set; }
    public int UsedCount { get; private set; }
    public DateTimeOffset? ValidUntil { get; private set; }
    public bool IsActive { get; private set; } = true;
    public bool FirstOrderOnly { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }

    private Coupon() { }

    public Coupon(Guid tenantId, Guid establishmentId, string code, CouponKind kind, long value, DateTimeOffset now)
    {
        Id = GuidV7.New();
        TenantId = Ensure.NotEmpty(tenantId, nameof(TenantId));
        EstablishmentId = Ensure.NotEmpty(establishmentId, nameof(EstablishmentId));
        CreatedAt = now;
        Update(code, null, kind, value, 0, null, null);
    }

    public static string NormalizeCode(string? code) =>
        new string((code ?? string.Empty).Where(char.IsLetterOrDigit).ToArray()).ToUpperInvariant();

    public void Update(string code, string? description, CouponKind kind, long value, long minimumOrderInCents, int? maxUses, DateTimeOffset? validUntil)
    {
        var normalized = NormalizeCode(code);

        if (normalized.Length is < 3 or > 20)
        {
            throw new ArgumentException("O código do cupom deve ter de 3 a 20 letras ou números.", nameof(code));
        }

        if (kind == CouponKind.Percent && value is < 1 or > 100)
        {
            throw new ArgumentException("O desconto em porcentagem deve ficar entre 1 e 100.", nameof(value));
        }

        if (kind == CouponKind.Fixed && value < 1)
        {
            throw new ArgumentException("O desconto em reais deve ser maior que zero.", nameof(value));
        }

        if (minimumOrderInCents < 0 || maxUses is < 1)
        {
            throw new ArgumentException("Pedido mínimo e limite de usos devem ser positivos.");
        }

        // Free delivery has no number of its own: it is worth the fee of each order.
        if (kind == CouponKind.FreeDelivery)
        {
            value = 0;
        }

        Code = normalized;
        Description = string.IsNullOrWhiteSpace(description) ? null : Ensure.MaxLength(description.Trim(), 120, nameof(description));
        Kind = kind;
        Value = value;
        MinimumOrderInCents = minimumOrderInCents;
        MaxUses = maxUses;
        ValidUntil = validUntil;
    }

    public void SetActive(bool active) => IsActive = active;

    public void SetFirstOrderOnly(bool value) => FirstOrderOnly = value;

    /// <summary>Why the code cannot be used now, or null when it can.</summary>
    public string? CheckUsable(long subtotalInCents, DateTimeOffset now)
    {
        if (!IsActive)
        {
            return "Este cupom não está mais ativo.";
        }

        if (ValidUntil is { } until && now > until)
        {
            return "Este cupom venceu.";
        }

        if (MaxUses is { } max && UsedCount >= max)
        {
            return "Este cupom já atingiu o limite de usos.";
        }

        if (subtotalInCents < MinimumOrderInCents)
        {
            return $"Este cupom vale para pedidos a partir de R$ {MinimumOrderInCents / 100m:0.00}.";
        }

        return null;
    }

    public long DiscountFor(long subtotalInCents)
    {
        var raw = Kind switch
        {
            CouponKind.Percent => subtotalInCents * Value / 100,
            CouponKind.Fixed => Value,
            _ => 0
        };
        return Math.Clamp(raw, 0, subtotalInCents);
    }

    public void Redeem() => UsedCount++;
}
