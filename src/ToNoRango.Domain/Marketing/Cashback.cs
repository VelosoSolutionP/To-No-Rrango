using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Primitives;

namespace ToNoRango.Domain.Marketing;

/// <summary>The store's cashback program. Off until the store turns it on, since it is the store's money.</summary>
public sealed class CashbackSettings : AggregateRoot
{
    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public bool IsEnabled { get; private set; }
    public int Percent { get; private set; } = 3;
    public int ValidDays { get; private set; } = 90;

    private CashbackSettings() { }

    public CashbackSettings(Guid tenantId, Guid establishmentId)
    {
        Id = GuidV7.New();
        TenantId = Ensure.NotEmpty(tenantId, nameof(TenantId));
        EstablishmentId = Ensure.NotEmpty(establishmentId, nameof(EstablishmentId));
    }

    public void Update(bool enabled, int percent, int validDays)
    {
        if (percent is < 1 or > 20)
        {
            throw new ArgumentException("O cashback deve ficar entre 1% e 20%.", nameof(percent));
        }

        if (validDays is < 30 or > 365)
        {
            throw new ArgumentException("A validade do saldo deve ficar entre 30 e 365 dias.", nameof(validDays));
        }

        IsEnabled = enabled;
        Percent = percent;
        ValidDays = validDays;
    }
}

/// <summary>
/// The balance of one phone in one store. On the public menu anyone can type any phone, so spending needs a code
/// sent to that phone's WhatsApp.
/// </summary>
public sealed class CashbackAccount : AggregateRoot
{
    public const int MaxCodeAttempts = 5;
    public static readonly TimeSpan CodeLifetime = TimeSpan.FromMinutes(10);
    public static readonly TimeSpan TokenLifetime = TimeSpan.FromMinutes(30);
    public static readonly TimeSpan BetweenCodes = TimeSpan.FromSeconds(60);

    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public string PhoneKey { get; private set; } = string.Empty;
    public long BalanceInCents { get; private set; }
    public DateTimeOffset ExpiresAt { get; private set; }
    public string? CodeHash { get; private set; }
    public DateTimeOffset? CodeSentAt { get; private set; }
    public int CodeAttempts { get; private set; }
    public string? TokenHash { get; private set; }
    public DateTimeOffset? TokenExpiresAt { get; private set; }

    private CashbackAccount() { }

    public CashbackAccount(Guid tenantId, Guid establishmentId, string phoneKey, DateTimeOffset now)
    {
        Id = GuidV7.New();
        TenantId = Ensure.NotEmpty(tenantId, nameof(TenantId));
        EstablishmentId = Ensure.NotEmpty(establishmentId, nameof(EstablishmentId));
        PhoneKey = Ensure.NotNullOrWhiteSpace(phoneKey, nameof(PhoneKey));
        ExpiresAt = now;
    }

    public long Available(DateTimeOffset now) => ExpiresAt > now ? BalanceInCents : 0;

    /// <summary>Every new earning renews the validity of the whole balance.</summary>
    public void Earn(long amountInCents, int validDays, DateTimeOffset now)
    {
        BalanceInCents = checked(Available(now) + Ensure.NotNegative(amountInCents, nameof(amountInCents)));
        ExpiresAt = now.AddDays(validDays);
    }

    public void Spend(long amountInCents, DateTimeOffset now)
    {
        if (amountInCents <= 0 || amountInCents > Available(now))
        {
            throw new InvalidOperationException("Saldo de cashback insuficiente.");
        }

        BalanceInCents -= amountInCents;
        TokenHash = null;
        TokenExpiresAt = null;
    }

    /// <summary>A cancelled order gives the balance back, with at least a month to use it.</summary>
    public void GiveBack(long amountInCents, DateTimeOffset now)
    {
        BalanceInCents = checked(Available(now) + amountInCents);
        var minimum = now.AddDays(30);
        ExpiresAt = ExpiresAt > minimum ? ExpiresAt : minimum;
    }

    public void TakeBack(long amountInCents) => BalanceInCents = Math.Max(0, BalanceInCents - amountInCents);

    public bool CanSendCode(DateTimeOffset now) => CodeSentAt is not { } sent || now - sent >= BetweenCodes;

    public void IssueCode(string codeHash, DateTimeOffset now)
    {
        CodeHash = codeHash;
        CodeSentAt = now;
        CodeAttempts = 0;
    }

    /// <summary>A right code turns into a short pass to spend the balance; wrong tries use the code up.</summary>
    public bool TryRedeemCode(string codeHash, string tokenHash, DateTimeOffset now)
    {
        if (CodeHash is null || CodeSentAt is not { } sent || now - sent > CodeLifetime || CodeAttempts >= MaxCodeAttempts)
        {
            return false;
        }

        CodeAttempts++;

        if (!string.Equals(CodeHash, codeHash, StringComparison.Ordinal))
        {
            return false;
        }

        CodeHash = null;
        TokenHash = tokenHash;
        TokenExpiresAt = now + TokenLifetime;
        return true;
    }

    public bool Accepts(string tokenHash, DateTimeOffset now) =>
        TokenHash is not null && TokenExpiresAt > now && string.Equals(TokenHash, tokenHash, StringComparison.Ordinal);
}

public enum CashbackEntryKind
{
    Earned = 1,
    Used = 2,
    Returned = 3,
    Revoked = 4
}

/// <summary>One movement of a balance. An order has at most one of each kind, so nothing is credited twice.</summary>
public sealed class CashbackEntry : AggregateRoot
{
    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public Guid AccountId { get; private set; }
    public Guid OrderId { get; private set; }
    public CashbackEntryKind Kind { get; private set; }
    public long AmountInCents { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }

    private CashbackEntry() { }

    public CashbackEntry(CashbackAccount account, Guid orderId, CashbackEntryKind kind, long amountInCents, DateTimeOffset now)
    {
        Id = GuidV7.New();
        TenantId = account.TenantId;
        EstablishmentId = account.EstablishmentId;
        AccountId = account.Id;
        OrderId = Ensure.NotEmpty(orderId, nameof(OrderId));
        Kind = kind;
        AmountInCents = Ensure.NotNegative(amountInCents, nameof(AmountInCents));
        CreatedAt = now;
    }
}

public static class CashbackRules
{
    /// <summary>At least one real is always left to pay, so a Pix or card charge can still be made.</summary>
    public const long MinimumLeftInCents = 100;

    public static long Usable(long balanceInCents, long subtotalInCents, long otherDiscountInCents) =>
        Math.Clamp(subtotalInCents - otherDiscountInCents - MinimumLeftInCents, 0, Math.Max(0, balanceInCents));

    /// <summary>Earned on what was paid for products; the delivery fee does not count.</summary>
    public static long Earned(long subtotalInCents, long discountInCents, int percent) =>
        Math.Max(0, subtotalInCents - discountInCents) * percent / 100;
}
