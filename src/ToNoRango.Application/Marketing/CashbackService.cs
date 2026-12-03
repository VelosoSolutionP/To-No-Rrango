using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Common;
using ToNoRango.Application.Orders;
using ToNoRango.Domain.Common;
using ToNoRango.Domain.Marketing;
using ToNoRango.Domain.Orders;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Results;

namespace ToNoRango.Application.Marketing;

public sealed record CashbackSettingsRequest(bool IsEnabled, int Percent, int ValidDays);

public sealed record CashbackSettingsDto(bool IsEnabled, int Percent, int ValidDays, int CustomersWithBalance, long OutstandingInCents);

public sealed record CashbackProgramDto(bool IsEnabled, int Percent);

public sealed record CashbackCodeRequest(string Phone);

public sealed record CashbackVerifyRequest(string Phone, string Code);

public sealed record CashbackPassDto(string Token, long BalanceInCents, DateTimeOffset ValidUntil);

public sealed class CashbackService(
    IRepository<CashbackSettings> settings,
    IRepository<CashbackAccount> accounts,
    IRepository<CashbackEntry> entries,
    IEstablishmentRepository establishments,
    OrderNotifier notifier,
    IUnitOfWork unitOfWork,
    IClock clock)
{
    public async Task<Result<CashbackSettingsDto>> GetAsync(Guid establishmentId, CancellationToken cancellationToken)
    {
        if (await establishments.GetByIdAsync(establishmentId, cancellationToken) is null)
        {
            return Result<CashbackSettingsDto>.Failure(CommonErrors.EstablishmentNotFound);
        }

        return await ToDtoAsync(establishmentId, await SettingsOfAsync(establishmentId, cancellationToken), cancellationToken);
    }

    public Task<Result<CashbackSettingsDto>> SaveAsync(Guid establishmentId, CashbackSettingsRequest request, CancellationToken cancellationToken) =>
        Guarded.RunAsync<CashbackSettingsDto>(async () =>
        {
            var establishment = await establishments.GetByIdAsync(establishmentId, cancellationToken);

            if (establishment is null)
            {
                return Result<CashbackSettingsDto>.Failure(CommonErrors.EstablishmentNotFound);
            }

            var current = await SettingsOfAsync(establishmentId, cancellationToken);

            if (current is null)
            {
                current = new CashbackSettings(establishment.TenantId, establishmentId);
                current.Update(request.IsEnabled, request.Percent, request.ValidDays);
                settings.Add(current);
            }
            else
            {
                current.Update(request.IsEnabled, request.Percent, request.ValidDays);
            }

            await unitOfWork.SaveChangesAsync(cancellationToken);
            return await ToDtoAsync(establishmentId, current, cancellationToken);
        });

    public async Task<Result<CashbackProgramDto>> ProgramAsync(string slug, CancellationToken cancellationToken)
    {
        var establishment = await establishments.GetBySlugAsync(slug, cancellationToken);

        if (establishment is null)
        {
            return Result<CashbackProgramDto>.Failure(CommonErrors.EstablishmentNotFound);
        }

        var current = await SettingsOfAsync(establishment.Id, cancellationToken);
        return new CashbackProgramDto(current?.IsEnabled ?? false, current?.Percent ?? 0);
    }

    /// <summary>Sends the code to the phone. The answer is always the same, so nobody learns who has a balance.</summary>
    public Task<Result<bool>> RequestCodeAsync(string slug, CashbackCodeRequest request, CancellationToken cancellationToken) =>
        Guarded.RunAsync<bool>(async () =>
        {
            var establishment = await establishments.GetBySlugAsync(slug, cancellationToken);

            if (establishment is null)
            {
                return Result<bool>.Failure(CommonErrors.EstablishmentNotFound);
            }

            if ((await SettingsOfAsync(establishment.Id, cancellationToken))?.IsEnabled != true || PhoneNumber.Digits(request.Phone).Length < 10)
            {
                return true;
            }

            var account = await AccountOfAsync(establishment.Id, request.Phone, cancellationToken);
            var now = clock.UtcNow;

            if (account is null || account.Available(now) <= 0 || !account.CanSendCode(now))
            {
                return true;
            }

            var code = RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6", CultureInfo.InvariantCulture);

            if (await notifier.NotifyPhoneAsync(establishment.TenantId, establishment.Id, request.Phone,
                    $"{code} é o seu código para usar o cashback no {establishment.Name}. Vale por 10 minutos. Se não foi você, ignore.", cancellationToken))
            {
                account.IssueCode(Hash(account.Id, code), now);
                await unitOfWork.SaveChangesAsync(cancellationToken);
            }

            return true;
        });

    public Task<Result<CashbackPassDto>> VerifyAsync(string slug, CashbackVerifyRequest request, CancellationToken cancellationToken) =>
        Guarded.RunAsync<CashbackPassDto>(async () =>
        {
            var establishment = await establishments.GetBySlugAsync(slug, cancellationToken);
            var account = establishment is null ? null : await AccountOfAsync(establishment.Id, request.Phone, cancellationToken);
            var refused = Result<CashbackPassDto>.Failure(AppErrors.Validation("Código inválido ou vencido. Peça um novo."));

            if (account is null)
            {
                return refused;
            }

            var now = clock.UtcNow;
            var token = Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(24));
            var accepted = account.TryRedeemCode(Hash(account.Id, (request.Code ?? string.Empty).Trim()), Hash(account.Id, token), now);

            // Saved either way: a wrong try has to be counted.
            await unitOfWork.SaveChangesAsync(cancellationToken);

            return accepted ? new CashbackPassDto(token, account.Available(now), account.ExpiresAt) : refused;
        });

    /// <summary>
    /// Takes from the balance for a new order, inside the order's own transaction. A WhatsApp sale already proves
    /// the phone; anywhere else the pass from the code is required. Returns the amount to discount.
    /// </summary>
    public async Task<Result<long>> SpendAsync(Order order, string? token, bool phoneProven, long otherDiscountInCents, CancellationToken cancellationToken)
    {
        if ((await SettingsOfAsync(order.EstablishmentId, cancellationToken))?.IsEnabled != true)
        {
            return 0L;
        }

        var account = await AccountOfAsync(order.EstablishmentId, order.CustomerPhone, cancellationToken);
        var now = clock.UtcNow;

        if (!phoneProven && (account is null || !account.Accepts(Hash(account.Id, token ?? string.Empty), now)))
        {
            return Result<long>.Failure(AppErrors.Validation("Confirme o código do cashback novamente."));
        }

        var amount = account is null ? 0 : CashbackRules.Usable(account.Available(now), order.SubtotalInCents, otherDiscountInCents);

        if (account is null || amount == 0)
        {
            return 0L;
        }

        account.Spend(amount, now);
        entries.Add(new CashbackEntry(account, order.Id, CashbackEntryKind.Used, amount, now));
        return amount;
    }

    /// <summary>The order arrived: credit its cashback once and tell the customer.</summary>
    public async Task OnDeliveredAsync(Order order, CancellationToken cancellationToken)
    {
        var current = await SettingsOfAsync(order.EstablishmentId, cancellationToken);

        if (current?.IsEnabled != true || PhoneNumber.Digits(order.CustomerPhone).Length < 10
            || await EntryOfAsync(order.Id, CashbackEntryKind.Earned, cancellationToken) is not null)
        {
            return;
        }

        var amount = CashbackRules.Earned(order.SubtotalInCents, order.DiscountInCents, current.Percent);

        if (amount <= 0)
        {
            return;
        }

        var now = clock.UtcNow;
        var account = await AccountOfAsync(order.EstablishmentId, order.CustomerPhone, cancellationToken);

        if (account is null)
        {
            account = new CashbackAccount(order.TenantId, order.EstablishmentId, PhoneNumber.Key(order.CustomerPhone), now);
            accounts.Add(account);
        }

        account.Earn(amount, current.ValidDays, now);
        entries.Add(new CashbackEntry(account, order.Id, CashbackEntryKind.Earned, amount, now));

        var store = await establishments.GetByIdAsync(order.EstablishmentId, cancellationToken);
        await notifier.NotifyAsync(order,
            $"Você ganhou {Money(amount)} de cashback{(store is null ? string.Empty : $" no {store.Name}")} 🎉\n"
            + $"Seu saldo é {Money(account.BalanceInCents)} e vale até {account.ExpiresAt.ToOffset(TimeSpan.FromHours(-3)):dd'/'MM'/'yyyy}. Use no próximo pedido.",
            cancellationToken);
    }

    /// <summary>Cancelled or refunded: what was used comes back and what was earned is taken away, each once.</summary>
    public async Task OnUndoneAsync(Order order, CancellationToken cancellationToken)
    {
        var now = clock.UtcNow;
        var used = await EntryOfAsync(order.Id, CashbackEntryKind.Used, cancellationToken);
        var earned = await EntryOfAsync(order.Id, CashbackEntryKind.Earned, cancellationToken);

        if (used is not null && await EntryOfAsync(order.Id, CashbackEntryKind.Returned, cancellationToken) is null
            && await accounts.FindAsync(used.AccountId, cancellationToken) is { } spender)
        {
            spender.GiveBack(used.AmountInCents, now);
            entries.Add(new CashbackEntry(spender, order.Id, CashbackEntryKind.Returned, used.AmountInCents, now));
        }

        if (earned is not null && await EntryOfAsync(order.Id, CashbackEntryKind.Revoked, cancellationToken) is null
            && await accounts.FindAsync(earned.AccountId, cancellationToken) is { } owner)
        {
            owner.TakeBack(earned.AmountInCents);
            entries.Add(new CashbackEntry(owner, order.Id, CashbackEntryKind.Revoked, earned.AmountInCents, now));
        }
    }

    private Task<CashbackSettings?> SettingsOfAsync(Guid establishmentId, CancellationToken cancellationToken) =>
        settings.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId, cancellationToken);

    private async Task<CashbackAccount?> AccountOfAsync(Guid establishmentId, string? phone, CancellationToken cancellationToken)
    {
        var key = PhoneNumber.Key(phone);
        return await accounts.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId && item.PhoneKey == key, cancellationToken);
    }

    private Task<CashbackEntry?> EntryOfAsync(Guid orderId, CashbackEntryKind kind, CancellationToken cancellationToken) =>
        entries.FirstOrDefaultAsync(item => item.OrderId == orderId && item.Kind == kind, cancellationToken);

    private async Task<CashbackSettingsDto> ToDtoAsync(Guid establishmentId, CashbackSettings? current, CancellationToken cancellationToken)
    {
        var now = clock.UtcNow;
        var open = await accounts.ListAsync(
            item => item.EstablishmentId == establishmentId && item.BalanceInCents > 0 && item.ExpiresAt > now,
            item => item.ExpiresAt,
            cancellationToken,
            take: 20000);

        return new CashbackSettingsDto(current?.IsEnabled ?? false, current?.Percent ?? 3, current?.ValidDays ?? 90, open.Count, open.Sum(item => item.BalanceInCents));
    }

    private static string Money(long cents) => $"R$ {(cents / 100m).ToString("0.00", CultureInfo.InvariantCulture).Replace('.', ',')}";

    private static string Hash(Guid accountId, string secret) =>
        Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes($"{accountId:N}:{secret}")));
}
