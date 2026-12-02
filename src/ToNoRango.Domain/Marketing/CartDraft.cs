using ToNoRango.Domain.Common;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Primitives;

namespace ToNoRango.Domain.Marketing;

/// <summary>
/// The cart a customer left at checkout without ordering. It exists so the store can remind them once.
/// It never touches the order: the draft is dropped the moment an order from the same phone is placed.
/// </summary>
public sealed class CartDraft : AggregateRoot
{
    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public string PhoneKey { get; private set; } = string.Empty;
    public string Phone { get; private set; } = string.Empty;
    public string CustomerName { get; private set; } = string.Empty;

    /// <summary>JSON list of { itemId, quantity, notes, optionIds }.</summary>
    public string ItemsJson { get; private set; } = "[]";
    public string Summary { get; private set; } = string.Empty;
    public long SubtotalInCents { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }
    public DateTimeOffset UpdatedAt { get; private set; }
    public DateTimeOffset? ReminderAt { get; private set; }

    public static readonly TimeSpan RemindAfter = TimeSpan.FromMinutes(20);
    public static readonly TimeSpan RemindUntil = TimeSpan.FromHours(3);

    private CartDraft() { }

    public CartDraft(Guid tenantId, Guid establishmentId, string phone, string customerName, string itemsJson, string summary, long subtotalInCents, DateTimeOffset now)
    {
        Id = GuidV7.New();
        TenantId = Ensure.NotEmpty(tenantId, nameof(TenantId));
        EstablishmentId = Ensure.NotEmpty(establishmentId, nameof(EstablishmentId));
        CreatedAt = now;
        Update(phone, customerName, itemsJson, summary, subtotalInCents, now);
    }

    public void Update(string phone, string customerName, string itemsJson, string summary, long subtotalInCents, DateTimeOffset now)
    {
        if (PhoneNumber.Digits(phone).Length < 10)
        {
            throw new ArgumentException("Telefone inválido.", nameof(phone));
        }

        Phone = PhoneNumber.ToWhatsApp(phone);
        PhoneKey = PhoneNumber.Key(phone);
        CustomerName = Ensure.MaxLength((customerName ?? string.Empty).Trim(), 120, nameof(customerName));
        ItemsJson = itemsJson;
        Summary = Ensure.MaxLength(summary, 300, nameof(summary));
        SubtotalInCents = subtotalInCents;
        UpdatedAt = now;
    }

    public bool NeedsReminder(DateTimeOffset now) =>
        ReminderAt is null && now - UpdatedAt >= RemindAfter && now - UpdatedAt <= RemindUntil;

    public void MarkReminded(DateTimeOffset now) => ReminderAt = now;
}
