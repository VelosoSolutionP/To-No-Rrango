using System.Security.Cryptography;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Primitives;

namespace ToNoRango.Domain.Fiscal;

/// <summary>
/// Who does the store's bookkeeping and how the monthly closing reaches them. It serves every tax
/// regime: the fiscal module (Presumido and Real) is a separate thing.
/// </summary>
public sealed class AccountingContact : AggregateRoot
{
    public const int DefaultDeliveryDay = 5;

    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public string Name { get; private set; } = string.Empty;
    public string? Email { get; private set; }
    public string? Phone { get; private set; }

    /// <summary>The accounting software the office uses, as the store knows it.</summary>
    public string? SoftwareName { get; private set; }
    public bool MonthlyDelivery { get; private set; }
    public int DeliveryDay { get; private set; } = DefaultDeliveryDay;

    /// <summary>Opens the accountant's download page. Changes when the person changes.</summary>
    public string Token { get; private set; } = string.Empty;

    /// <summary>Last month delivered, as yyyy-MM.</summary>
    public string? LastPeriod { get; private set; }
    public DateTimeOffset? LastSentAt { get; private set; }
    public string? LastSentBy { get; private set; }
    public DateTimeOffset? LastAttemptAt { get; private set; }
    public string? LastError { get; private set; }

    private AccountingContact() { }

    public AccountingContact(Guid tenantId, Guid establishmentId)
    {
        Id = GuidV7.New();
        TenantId = Ensure.NotEmpty(tenantId, nameof(tenantId));
        EstablishmentId = Ensure.NotEmpty(establishmentId, nameof(establishmentId));
        Token = NewToken();
    }

    public void Update(string name, string? email, string? phone, string? software, bool monthlyDelivery, int deliveryDay)
    {
        var cleanName = Ensure.MaxLength(Ensure.NotNullOrWhiteSpace(name, nameof(name)).Trim(), 120, nameof(name));
        var cleanEmail = Clean(email, 200)?.ToLowerInvariant();
        var digits = new string((phone ?? string.Empty).Where(char.IsAsciiDigit).ToArray());

        if (cleanEmail is not null && (!cleanEmail.Contains('@') || cleanEmail.Contains(' ')))
        {
            throw new ArgumentException("E-mail da contabilidade inválido.", nameof(email));
        }

        if (digits.Length is > 0 and (< 10 or > 13))
        {
            throw new ArgumentException("WhatsApp da contabilidade com DDD.", nameof(phone));
        }

        if (cleanEmail is null && digits.Length == 0)
        {
            throw new ArgumentException("Informe o e-mail ou o WhatsApp da contabilidade.", nameof(email));
        }

        if (deliveryDay is < 1 or > 28)
        {
            throw new ArgumentException("O dia do envio vai de 1 a 28.", nameof(deliveryDay));
        }

        var cleanPhone = digits.Length == 0 ? null : digits;

        // Another person, another door: whoever had the old link loses it.
        if (Name.Length > 0 && (cleanEmail != Email || cleanPhone != Phone))
        {
            RotateToken();
            LastPeriod = null;
            LastAttemptAt = null;
            LastError = null;
        }

        Name = cleanName;
        Email = cleanEmail;
        Phone = cleanPhone;
        SoftwareName = Clean(software, 60);
        MonthlyDelivery = monthlyDelivery;
        DeliveryDay = deliveryDay;
    }

    public void RotateToken() => Token = NewToken();

    public void RecordDelivery(string period, string channels, DateTimeOffset now)
    {
        LastPeriod = period;
        LastSentAt = now;
        LastSentBy = channels;
        LastAttemptAt = now;
        LastError = null;
    }

    public void RecordFailure(string reason, DateTimeOffset now)
    {
        LastAttemptAt = now;
        LastError = reason.Length > 300 ? reason[..300] : reason;
    }

    private static string? Clean(string? value, int max) =>
        string.IsNullOrWhiteSpace(value) ? null : Ensure.MaxLength(value.Trim(), max, nameof(value));

    private static string NewToken() => Convert.ToHexString(RandomNumberGenerator.GetBytes(24)).ToLowerInvariant();
}

public static class AccountingRules
{
    /// <summary>How many closed months the accountant can download.</summary>
    public const int MonthsAvailable = 12;
    private static readonly TimeSpan RetryAfter = TimeSpan.FromHours(20);

    public static string Period(int year, int month) => $"{year:0000}-{month:00}";

    public static (int Year, int Month) PreviousMonth(DateTimeOffset local)
    {
        var previous = new DateTime(local.Year, local.Month, 1).AddMonths(-1);
        return (previous.Year, previous.Month);
    }

    /// <summary>Only months already over, up to a year back.</summary>
    public static bool IsAvailable(int year, int month, DateTimeOffset local)
    {
        if (month is < 1 or > 12 || year is < 2020 or > 2100)
        {
            return false;
        }

        var distance = (local.Year - year) * 12 + local.Month - month;
        return distance is >= 1 and <= MonthsAvailable;
    }

    /// <summary>From the chosen day on, between 9h and 18h, once per month; a failure is tried again the next day.</summary>
    public static bool IsDue(AccountingContact contact, DateTimeOffset local, DateTimeOffset now)
    {
        var (year, month) = PreviousMonth(local);

        return contact.MonthlyDelivery
            && local.Day >= contact.DeliveryDay
            && local.Hour is >= 9 and < 18
            && contact.LastPeriod != Period(year, month)
            && (contact.LastAttemptAt is null || now - contact.LastAttemptAt >= RetryAfter);
    }
}
