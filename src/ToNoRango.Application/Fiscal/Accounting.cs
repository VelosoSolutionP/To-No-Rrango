using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Common;
using ToNoRango.Application.Orders;
using ToNoRango.Domain.Establishments;
using ToNoRango.Domain.Fiscal;
using ToNoRango.Domain.Inventory;
using ToNoRango.Domain.Orders;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Results;

namespace ToNoRango.Application.Fiscal;

public sealed record AccountingRequest(string Name, string? Email, string? Phone, string? SoftwareName, bool MonthlyDelivery, int DeliveryDay = AccountingContact.DefaultDeliveryDay);

public sealed record AccountingContactDto(
    string Name, string? Email, string? Phone, string? SoftwareName, bool MonthlyDelivery, int DeliveryDay, string Link,
    string? LastPeriod, DateTimeOffset? LastSentAt, string? LastSentBy, string? LastError);

public sealed record AccountingMonthDto(int Year, int Month);

public sealed record AccountingDto(AccountingContactDto? Contact, IReadOnlyList<AccountingMonthDto> Months, bool EmailConfigured);

/// <summary>What was sent. Text is the same message, for the store to send by hand when nothing went out alone.</summary>
public sealed record AccountingSendDto(bool Sent, string Channels, string Text, string? Phone, string? Problem);

public sealed record AccountingPageDto(string StoreName, string AccountantName, IReadOnlyList<AccountingMonthDto> Months);

public sealed record AccountingFileDto(byte[] Data, string FileName);

public sealed class AccountingService(
    IRepository<AccountingContact> contacts,
    IRepository<Order> orders,
    IRepository<PurchaseEntry> purchases,
    IEstablishmentRepository establishments,
    OrderNotifier notifier,
    IAppUrls urls,
    IUnitOfWork unitOfWork,
    IClock clock,
    IEmailSender? mail = null)
{
    private static readonly Error NotFound = AppErrors.NotFound("accounting.not_found", "Link inválido ou trocado pela loja.");
    private static readonly Error NoContact = AppErrors.Conflict("accounting.no_contact", "Cadastre a contabilidade primeiro.");

    public async Task<Result<AccountingDto>> GetAsync(Guid establishmentId, CancellationToken cancellationToken)
    {
        if (await establishments.GetByIdAsync(establishmentId, cancellationToken) is not { } store)
        {
            return Result<AccountingDto>.Failure(CommonErrors.EstablishmentNotFound);
        }

        var contact = await contacts.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId, cancellationToken);
        return ToDto(contact, store);
    }

    public Task<Result<AccountingDto>> SaveAsync(Guid establishmentId, AccountingRequest request, CancellationToken cancellationToken) =>
        Guarded.RunAsync<AccountingDto>(async () =>
        {
            if (await establishments.GetByIdAsync(establishmentId, cancellationToken) is not { } store)
            {
                return Result<AccountingDto>.Failure(CommonErrors.EstablishmentNotFound);
            }

            var contact = await contacts.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId, cancellationToken);
            var isNew = contact is null;
            contact ??= new AccountingContact(store.TenantId, establishmentId);
            contact.Update(request.Name, request.Email, request.Phone, request.SoftwareName, request.MonthlyDelivery, request.DeliveryDay);

            if (isNew)
            {
                contacts.Add(contact);
            }

            await unitOfWork.SaveChangesAsync(cancellationToken);
            return ToDto(contact, store);
        });

    public Task<Result<AccountingDto>> RotateLinkAsync(Guid establishmentId, CancellationToken cancellationToken) =>
        Guarded.RunAsync<AccountingDto>(async () =>
        {
            if (await establishments.GetByIdAsync(establishmentId, cancellationToken) is not { } store)
            {
                return Result<AccountingDto>.Failure(CommonErrors.EstablishmentNotFound);
            }

            if (await contacts.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId, cancellationToken) is not { } contact)
            {
                return Result<AccountingDto>.Failure(NoContact);
            }

            contact.RotateToken();
            await unitOfWork.SaveChangesAsync(cancellationToken);
            return ToDto(contact, store);
        });

    /// <summary>The store downloads a closed month.</summary>
    public async Task<Result<AccountingFileDto>> FileAsync(Guid establishmentId, int year, int month, CancellationToken cancellationToken) =>
        await establishments.GetByIdAsync(establishmentId, cancellationToken) is { } store
            ? await BuildAsync(store, year, month, cancellationToken)
            : Result<AccountingFileDto>.Failure(CommonErrors.EstablishmentNotFound);

    public async Task<Result<AccountingPageDto>> PageAsync(string token, CancellationToken cancellationToken)
    {
        if (await FindAsync(token, cancellationToken) is not var (contact, store))
        {
            return Result<AccountingPageDto>.Failure(NotFound);
        }

        return new AccountingPageDto(store.Name, contact.Name, Months(Local(store)));
    }

    public async Task<Result<AccountingFileDto>> PublicFileAsync(string token, int year, int month, CancellationToken cancellationToken) =>
        await FindAsync(token, cancellationToken) is var (_, store)
            ? await BuildAsync(store, year, month, cancellationToken)
            : Result<AccountingFileDto>.Failure(NotFound);

    /// <summary>
    /// Sends the link of the previous month by every channel that works. Used by the button and by the
    /// monthly round; only a message that really left marks the month as delivered.
    /// </summary>
    public Task<Result<AccountingSendDto>> SendAsync(Guid establishmentId, CancellationToken cancellationToken) =>
        Guarded.RunAsync<AccountingSendDto>(async () =>
        {
            if (await establishments.GetByIdAsync(establishmentId, cancellationToken) is not { } store)
            {
                return Result<AccountingSendDto>.Failure(CommonErrors.EstablishmentNotFound);
            }

            if (await contacts.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId, cancellationToken) is not { } contact)
            {
                return Result<AccountingSendDto>.Failure(NoContact);
            }

            var (year, month) = AccountingRules.PreviousMonth(Local(store));
            var label = $"{month:00}/{year}";
            var text = $"Olá, {contact.Name}! O fechamento de {label} da {store.Name} está pronto para baixar: {urls.AccountingUrl(contact.Token)}\n"
                + "São as vendas e compras registradas no sistema, para conferência.";
            var channels = new List<string>();
            var problems = new List<string>();

            if (contact.Email is { } email)
            {
                if (mail is not { IsConfigured: true })
                {
                    problems.Add("o servidor ainda não tem envio de e-mail configurado");
                }
                else if (await TryMailAsync(new EmailMessage(email, $"Fechamento {label} - {store.Name}", text), cancellationToken) is { } failure)
                {
                    problems.Add($"o e-mail não saiu ({failure})");
                }
                else
                {
                    channels.Add("e-mail");
                }
            }

            if (contact.Phone is { } phone)
            {
                if (await notifier.NotifyPhoneAsync(store.TenantId, store.Id, phone, text, cancellationToken))
                {
                    channels.Add("WhatsApp");
                }
                else
                {
                    problems.Add("o WhatsApp da loja não está pronto para enviar");
                }
            }

            var now = clock.UtcNow;
            var problem = problems.Count == 0 ? null : string.Join("; ", problems);

            if (channels.Count > 0)
            {
                contact.RecordDelivery(AccountingRules.Period(year, month), string.Join(" e ", channels), now);
            }
            else
            {
                contact.RecordFailure(problem ?? "nenhum canal disponível", now);
            }

            await unitOfWork.SaveChangesAsync(cancellationToken);
            return new AccountingSendDto(channels.Count > 0, string.Join(" e ", channels), text, contact.Phone, problem);
        });

    private async Task<string?> TryMailAsync(EmailMessage message, CancellationToken cancellationToken)
    {
        try
        {
            return await mail!.SendAsync(message, cancellationToken);
        }
        catch (Exception failure) when (failure is not OperationCanceledException)
        {
            return failure.Message;
        }
    }

    private async Task<Result<AccountingFileDto>> BuildAsync(Establishment store, int year, int month, CancellationToken cancellationToken)
    {
        var local = Local(store);

        if (!AccountingRules.IsAvailable(year, month, local))
        {
            return Result<AccountingFileDto>.Failure(AppErrors.Validation("Escolha um mês já encerrado, dos últimos 12."));
        }

        var offset = local.Offset;
        var start = new DateTimeOffset(year, month, 1, 0, 0, 0, offset).ToUniversalTime();
        var end = start.AddMonths(1);
        var first = new DateOnly(year, month, 1);
        var last = first.AddMonths(1).AddDays(-1);
        var id = store.Id;
        var sold = await orders.ListAsync(order => order.EstablishmentId == id && order.CreatedAt >= start && order.CreatedAt < end, order => order.CreatedAt, cancellationToken, take: 100_000);
        var bought = await purchases.ListAsync(item => item.EstablishmentId == id && item.IssuedOn >= first && item.IssuedOn <= last, item => item.IssuedOn, cancellationToken, take: 5000);
        var period = AccountingRules.Period(year, month);

        return new AccountingFileDto(SalesReport.Zip(store.Name, period, sold, bought, offset), $"fechamento-{store.Slug}-{period}.zip");
    }

    private async Task<(AccountingContact Contact, Establishment Store)?> FindAsync(string token, CancellationToken cancellationToken)
    {
        if (token is not { Length: 48 } || !token.All(char.IsAsciiHexDigitLower))
        {
            return null;
        }

        var contact = await contacts.FirstOrDefaultAsync(item => item.Token == token, cancellationToken);
        var store = contact is null ? null : await establishments.GetByIdAsync(contact.EstablishmentId, cancellationToken);
        return contact is null || store is not { IsActive: true } ? null : (contact, store);
    }

    private DateTimeOffset Local(Establishment store) => TimeZoneInfo.ConvertTime(clock.UtcNow, TimeZoneInfo.FindSystemTimeZoneById(store.TimeZone));

    private static IReadOnlyList<AccountingMonthDto> Months(DateTimeOffset local) =>
        Enumerable.Range(1, AccountingRules.MonthsAvailable)
            .Select(back => new DateTime(local.Year, local.Month, 1).AddMonths(-back))
            .Select(month => new AccountingMonthDto(month.Year, month.Month))
            .ToList();

    private AccountingDto ToDto(AccountingContact? contact, Establishment store) =>
        new(contact is null
                ? null
                : new AccountingContactDto(contact.Name, contact.Email, contact.Phone, contact.SoftwareName, contact.MonthlyDelivery, contact.DeliveryDay,
                    urls.AccountingUrl(contact.Token), contact.LastPeriod, contact.LastSentAt, contact.LastSentBy, contact.LastError),
            Months(Local(store)),
            mail?.IsConfigured ?? false);
}
