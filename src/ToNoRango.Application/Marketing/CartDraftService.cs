using System.Text.Json;
using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Common;
using ToNoRango.Domain.Common;
using ToNoRango.Domain.Marketing;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Results;

namespace ToNoRango.Application.Marketing;

public sealed record CartDraftLine(Guid ItemId, int Quantity, string? Notes, IReadOnlyList<Guid>? OptionIds);

public sealed record CartDraftRequest(string CustomerName, string CustomerPhone, IReadOnlyList<CartDraftLine> Items);

public sealed record CartDraftDto(string Slug, IReadOnlyList<CartDraftLine> Items);

/// <summary>Keeps the cart a customer left at checkout, to remind them once. Failures here never reach the order flow.</summary>
public sealed class CartDraftService(
    IRepository<CartDraft> drafts,
    IEstablishmentRepository establishments,
    IMenuRepository menu,
    IUnitOfWork unitOfWork,
    IClock clock)
{
    private const int MaxLines = 30;

    public Task<Result<bool>> SaveAsync(string slug, CartDraftRequest request, CancellationToken cancellationToken) =>
        Guarded.RunAsync<bool>(async () =>
        {
            var establishment = await establishments.GetBySlugAsync(slug, cancellationToken);

            if (establishment is null || !establishment.IsActive)
            {
                return Result<bool>.Failure(AppErrors.NotFound("establishment.not_found", "Estabelecimento não encontrado."));
            }

            var lines = new List<CartDraftLine>();
            var names = new List<string>();
            long subtotal = 0;

            foreach (var line in (request.Items ?? []).Take(MaxLines))
            {
                var item = await menu.GetItemAsync(line.ItemId, cancellationToken);

                if (item is null || item.EstablishmentId != establishment.Id || line.Quantity is < 1 or > 99)
                {
                    continue;
                }

                lines.Add(new CartDraftLine(line.ItemId, line.Quantity, line.Notes?.Trim(), line.OptionIds ?? []));
                names.Add($"{line.Quantity}× {item.Name}");
                subtotal += item.PriceInCents * line.Quantity;
            }

            var key = PhoneNumber.Key(request.CustomerPhone);
            var existing = await drafts.FirstOrDefaultAsync(draft => draft.EstablishmentId == establishment.Id && draft.PhoneKey == key, cancellationToken);

            if (lines.Count == 0)
            {
                if (existing is not null)
                {
                    drafts.Remove(existing);
                    await unitOfWork.SaveChangesAsync(cancellationToken);
                }

                return true;
            }

            var json = JsonSerializer.Serialize(lines);
            var summary = string.Join(", ", names);
            summary = summary.Length > 300 ? summary[..297] + "..." : summary;

            if (existing is null)
            {
                drafts.Add(new CartDraft(establishment.TenantId, establishment.Id, request.CustomerPhone, request.CustomerName, json, summary, subtotal, clock.UtcNow));
            }
            else
            {
                existing.Update(request.CustomerPhone, request.CustomerName, json, summary, subtotal, clock.UtcNow);
            }

            await unitOfWork.SaveChangesAsync(cancellationToken);
            return true;
        });

    public async Task<Result<CartDraftDto>> GetAsync(Guid id, CancellationToken cancellationToken)
    {
        var draft = await drafts.FindAsync(id, cancellationToken);
        var store = draft is null ? null : await establishments.GetByIdAsync(draft.EstablishmentId, cancellationToken);

        if (draft is null || store is null)
        {
            return Result<CartDraftDto>.Failure(AppErrors.NotFound("cart.not_found", "Este carrinho não está mais disponível."));
        }

        var lines = JsonSerializer.Deserialize<List<CartDraftLine>>(draft.ItemsJson) ?? [];
        return new CartDraftDto(store.Slug, lines);
    }

    /// <summary>The customer ordered: the draft is no longer a lost sale. Never throws.</summary>
    public async Task DiscardAsync(Guid establishmentId, string? phone, CancellationToken cancellationToken)
    {
        try
        {
            var key = PhoneNumber.Key(phone);
            var existing = await drafts.FirstOrDefaultAsync(draft => draft.EstablishmentId == establishmentId && draft.PhoneKey == key, cancellationToken);

            if (existing is not null)
            {
                drafts.Remove(existing);
                await unitOfWork.SaveChangesAsync(cancellationToken);
            }
        }
        catch (Exception)
        {
            // The order is already saved; a leftover draft only means a later reminder the worker also checks.
        }
    }
}
