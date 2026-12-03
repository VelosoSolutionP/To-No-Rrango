using ToNoRango.Domain.Common;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Primitives;

namespace ToNoRango.Domain.Marketing;

/// <summary>The store's choice to call back customers who stopped ordering. Off until the store turns it on.</summary>
public sealed class WinBackSettings : AggregateRoot
{
    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public bool IsEnabled { get; private set; }
    public Guid? CouponId { get; private set; }
    public int InactiveDays { get; private set; } = 30;

    private WinBackSettings() { }

    public WinBackSettings(Guid tenantId, Guid establishmentId)
    {
        Id = GuidV7.New();
        TenantId = Ensure.NotEmpty(tenantId, nameof(TenantId));
        EstablishmentId = Ensure.NotEmpty(establishmentId, nameof(EstablishmentId));
    }

    public void Update(bool enabled, Guid? couponId, int inactiveDays)
    {
        if (inactiveDays is < 15 or > 120)
        {
            throw new ArgumentException("Escolha de 15 a 120 dias sem pedir.", nameof(inactiveDays));
        }

        if (enabled && couponId is null)
        {
            throw new ArgumentException("Escolha o cupom que vai junto com o convite.", nameof(couponId));
        }

        IsEnabled = enabled;
        CouponId = couponId;
        InactiveDays = inactiveDays;
    }
}

/// <summary>When a phone was last invited back, and whether it asked not to receive offers anymore.</summary>
public sealed class WinBackContact : AggregateRoot
{
    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public string PhoneKey { get; private set; } = string.Empty;
    public DateTimeOffset LastSentAt { get; private set; }
    public DateTimeOffset? OptedOutAt { get; private set; }

    private WinBackContact() { }

    public WinBackContact(Guid tenantId, Guid establishmentId, string phoneKey, DateTimeOffset now)
    {
        Id = GuidV7.New();
        TenantId = Ensure.NotEmpty(tenantId, nameof(TenantId));
        EstablishmentId = Ensure.NotEmpty(establishmentId, nameof(EstablishmentId));
        PhoneKey = Ensure.NotNullOrWhiteSpace(phoneKey, nameof(PhoneKey));
        LastSentAt = now;
    }

    public void MarkSent(DateTimeOffset now) => LastSentAt = now;

    public void OptOut(DateTimeOffset now) => OptedOutAt ??= now;
}

public sealed record PastOrder(string Phone, string CustomerName, DateTimeOffset CreatedAt);

public sealed record WinBackTarget(string PhoneKey, string Phone, string CustomerName, DateTimeOffset LastOrderAt);

public static class WinBackRules
{
    /// <summary>Older than this and the customer is treated as a stranger: no message.</summary>
    public const int ForgetAfterDays = 180;

    /// <summary>The same phone is invited at most once in this period.</summary>
    public const int DaysBetweenInvites = 90;

    /// <summary>A ceiling per store per day, so the number does not look like a spammer.</summary>
    public const int DailyLimit = 20;

    public static IReadOnlyList<WinBackTarget> Select(
        IEnumerable<PastOrder> orders, IEnumerable<WinBackContact> contacts, int inactiveDays, DateTimeOffset now)
    {
        var blocked = contacts
            .Where(contact => contact.OptedOutAt is not null || now - contact.LastSentAt < TimeSpan.FromDays(DaysBetweenInvites))
            .Select(contact => contact.PhoneKey)
            .ToHashSet();

        return orders
            .Where(order => PhoneNumber.Digits(order.Phone).Length >= 10)
            .GroupBy(order => PhoneNumber.Key(order.Phone))
            .Where(group => !blocked.Contains(group.Key))
            .Select(group => (group.Key, Last: group.MaxBy(order => order.CreatedAt)!))
            .Where(entry => now - entry.Last.CreatedAt >= TimeSpan.FromDays(inactiveDays)
                && now - entry.Last.CreatedAt <= TimeSpan.FromDays(ForgetAfterDays))
            .OrderByDescending(entry => entry.Last.CreatedAt)
            .Select(entry => new WinBackTarget(entry.Key, entry.Last.Phone, entry.Last.CustomerName, entry.Last.CreatedAt))
            .ToList();
    }

    /// <summary>The customer's exact words for leaving the list.</summary>
    public static bool IsOptOut(string text) => text.Trim().TrimEnd('.', '!').ToLowerInvariant() is "sair" or "parar";

    public static string Invitation(string customerName, string storeName, Coupon coupon, string menuUrl)
    {
        var name = customerName.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? "tudo bem";
        var discount = coupon.Kind switch
        {
            CouponKind.Percent => $"{coupon.Value}% de desconto",
            CouponKind.Fixed => $"R$ {Reais(coupon.Value)} de desconto",
            _ => "entrega grátis"
        };
        var minimum = coupon.MinimumOrderInCents > 0 ? $" em pedidos a partir de R$ {Reais(coupon.MinimumOrderInCents)}" : string.Empty;

        return $"Oi, {name}! Faz um tempo que você não pede no {storeName} 😊\n"
            + $"Use o cupom {coupon.Code} e ganhe {discount}{minimum}: {menuUrl}\n"
            + "Para não receber mais ofertas, responda SAIR.";
    }

    // The server runs without culture data, so the Brazilian comma is put by hand.
    private static string Reais(long cents) => (cents / 100m).ToString("0.00", System.Globalization.CultureInfo.InvariantCulture).Replace('.', ',');
}
