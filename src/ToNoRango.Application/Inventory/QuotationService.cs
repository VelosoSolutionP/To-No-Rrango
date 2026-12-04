using System.Globalization;
using System.Security.Cryptography;
using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Common;
using ToNoRango.Application.Orders;
using ToNoRango.Domain.Inventory;
using ToNoRango.Domain.Parties;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Results;

namespace ToNoRango.Application.Inventory;

public sealed record QuoteLineRequest(Guid? StockItemId, string Name, string Unit, decimal Quantity);

public sealed record CreateQuotationRequest(string Title, int Hours, bool MayMentionCompetition, IReadOnlyList<QuoteLineRequest> Lines, IReadOnlyList<Guid> SupplierIds);

/// <summary>BidId buys everything from that supplier; without it the recommended plan is used.</summary>
public sealed record AwardRequest(Guid? BidId);

public sealed record PriceRequest(Guid LineId, long UnitPriceInCents);

public sealed record SubmitBidRequest(IReadOnlyList<PriceRequest> Prices, long FreightInCents, int? DeliveryDays, int? PaymentDays, long MinimumOrderInCents, string? Notes);

public sealed record CounterRequest(IReadOnlyList<PriceRequest> Prices, bool IsFinal);

public sealed record QuotationSummaryDto(Guid Id, string Title, QuotationStatus Status, DateTimeOffset CreatedAt, DateTimeOffset Deadline, int Lines, int Suppliers, int Answered);

public sealed record BidDto(
    Guid Id, string SupplierName, string? Phone, BidStatus Status, int Round, string Link, string InviteText,
    IReadOnlyList<BidOffer> Offers, BidTerms Terms, string? DocumentName, IReadOnlyList<DocumentCheckLine> DocumentChecks,
    long FirstTotalInCents, long CurrentTotalInCents, string? OrderText, DateTimeOffset? RespondedAt);

public sealed record QuotationDto(
    Guid Id, string Title, QuotationStatus Status, bool MayMentionCompetition, DateTimeOffset CreatedAt, DateTimeOffset Deadline,
    IReadOnlyList<QuoteLine> Lines, IReadOnlyList<BidDto> Bids, PurchasePlan? Plan);

public sealed record SupplierMessageDto(string SupplierName, string? Phone, string Text, bool SentByWhatsApp);

public sealed record QuotationResultDto(QuotationDto Quotation, IReadOnlyList<SupplierMessageDto> Messages);

/// <summary>What the supplier sees: only their own proposal, never anything about the others.</summary>
public sealed record SupplierPageDto(
    string StoreName, string SupplierName, string Title, bool IsOpen, DateTimeOffset Deadline, BidStatus Status, int Round, int MaxRounds,
    IReadOnlyList<QuoteLine> Lines, IReadOnlyList<BidOffer> Offers, BidTerms Terms, Ask? Ask,
    IReadOnlyList<DocumentCheckLine> DocumentChecks, string? OrderText);

public sealed record SupplierDocumentDto(byte[] Data, string ContentType, string FileName);

public sealed class QuotationService(
    IRepository<Quotation> quotations,
    IRepository<QuotationBid> bids,
    IRepository<Supplier> suppliers,
    IRepository<StockItem> stockItems,
    IEstablishmentRepository establishments,
    OrderNotifier notifier,
    IAppUrls urls,
    IPdfText pdf,
    IUnitOfWork unitOfWork,
    IClock clock)
{
    private static readonly Error NotFound = AppErrors.NotFound("quotation.not_found", "Cotação não encontrada.");
    private static readonly TimeSpan BetweenNotices = TimeSpan.FromHours(1);

    /// <summary>What is at or below the minimum stock, with a quantity that brings it back to twice the minimum.</summary>
    public async Task<Result<IReadOnlyList<QuoteLineRequest>>> SuggestAsync(Guid establishmentId, CancellationToken cancellationToken)
    {
        var items = await stockItems.ListAsync(item => item.EstablishmentId == establishmentId && item.IsActive, item => item.Name, cancellationToken, take: 2000);

        return items
            .Where(item => item.IsLow)
            .Take(Quotation.MaxLines)
            .Select(item => new QuoteLineRequest(item.Id, item.Name, item.Unit, Math.Max((item.MinimumQuantity * 2) - Math.Max(item.QuantityOnHand, 0), item.MinimumQuantity)))
            .ToList();
    }

    public async Task<Result<IReadOnlyList<QuotationSummaryDto>>> ListAsync(Guid establishmentId, CancellationToken cancellationToken)
    {
        var list = await quotations.ListAsync(item => item.EstablishmentId == establishmentId, item => item.CreatedAt, cancellationToken, descending: true, take: 50);
        var ids = list.Select(item => item.Id).ToList();
        // Only what the list needs: the attached documents stay in the database.
        var answered = await bids.ListAsync(bid => ids.Contains(bid.QuotationId) && bid.RespondedAt != null, bid => bid.CreatedAt, cancellationToken, take: 750);
        var invited = new Dictionary<Guid, int>();

        foreach (var id in ids)
        {
            invited[id] = await bids.CountAsync(bid => bid.QuotationId == id, cancellationToken);
        }

        return list
            .Select(item => new QuotationSummaryDto(item.Id, item.Title, item.Status, item.CreatedAt, item.Deadline, item.Lines.Count, invited[item.Id], answered.Count(bid => bid.QuotationId == item.Id)))
            .ToList();
    }

    public async Task<Result<IReadOnlyList<MonthSavings>>> SavingsAsync(Guid establishmentId, CancellationToken cancellationToken)
    {
        var since = clock.UtcNow.AddMonths(-7);
        var closed = await quotations.ListAsync(
            item => item.EstablishmentId == establishmentId && item.Status == QuotationStatus.Closed && item.ClosedAt >= since,
            item => item.CreatedAt, cancellationToken, descending: true, take: 2000);

        return Result<IReadOnlyList<MonthSavings>>.Success(SavingsReport.ByMonth(closed, clock.UtcNow, 6));
    }

    public async Task<Result<QuotationDto>> GetAsync(Guid establishmentId, Guid quotationId, CancellationToken cancellationToken)
    {
        var quotation = await quotations.FirstOrDefaultAsync(item => item.Id == quotationId && item.EstablishmentId == establishmentId, cancellationToken);
        return quotation is null ? Result<QuotationDto>.Failure(NotFound) : await ToDtoAsync(quotation, cancellationToken);
    }

    public Task<Result<QuotationResultDto>> CreateAsync(Guid establishmentId, CreateQuotationRequest request, CancellationToken cancellationToken) =>
        Guarded.RunAsync<QuotationResultDto>(async () =>
        {
            var store = await establishments.GetByIdAsync(establishmentId, cancellationToken);

            if (store is null)
            {
                return Result<QuotationResultDto>.Failure(CommonErrors.EstablishmentNotFound);
            }

            var ids = (request.SupplierIds ?? []).Distinct().ToList();

            if (ids.Count is 0 or > 15)
            {
                return Result<QuotationResultDto>.Failure(AppErrors.Validation("Escolha de 1 a 15 fornecedores."));
            }

            var chosen = await suppliers.ListAsync(supplier => supplier.EstablishmentId == establishmentId && supplier.IsActive && ids.Contains(supplier.Id), supplier => supplier.Name, cancellationToken);

            if (chosen.Count != ids.Count)
            {
                return Result<QuotationResultDto>.Failure(AppErrors.Validation("Há um fornecedor inativo ou que não é desta loja."));
            }

            var now = clock.UtcNow;
            var lines = (request.Lines ?? []).Select(line => new QuoteLine(Guid.NewGuid(), line.StockItemId, line.Name, line.Unit, line.Quantity)).ToList();
            var quotation = new Quotation(store.TenantId, store.Id, request.Title, lines, request.Hours, request.MayMentionCompetition, now);
            quotations.Add(quotation);
            var messages = new List<SupplierMessageDto>();

            foreach (var supplier in chosen)
            {
                var bid = new QuotationBid(store.TenantId, store.Id, quotation.Id, supplier.Id, supplier.TradeName ?? supplier.Name, supplier.Phone, Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(24)), now);
                bids.Add(bid);
                messages.Add(await SendAsync(bid, InviteText(bid, quotation, store.Name), cancellationToken));
            }

            await unitOfWork.SaveChangesAsync(cancellationToken);
            return new QuotationResultDto(await ToDtoAsync(quotation, cancellationToken), messages);
        });

    /// <summary>Closes the quotation and sends each winning supplier their order.</summary>
    public Task<Result<QuotationResultDto>> AwardAsync(Guid establishmentId, Guid quotationId, AwardRequest request, CancellationToken cancellationToken) =>
        Guarded.RunAsync<QuotationResultDto>(async () =>
        {
            var quotation = await quotations.FirstOrDefaultAsync(item => item.Id == quotationId && item.EstablishmentId == establishmentId, cancellationToken);
            var store = await establishments.GetByIdAsync(establishmentId, cancellationToken);

            if (quotation is null || store is null)
            {
                return Result<QuotationResultDto>.Failure(NotFound);
            }

            var all = await BidsOfAsync(quotation.Id, cancellationToken);
            var lines = quotation.Lines;
            var plan = request.BidId is { } only
                ? all.FirstOrDefault(bid => bid.Id == only && bid.HasLiveOffer) is { } single ? PurchasePlanner.Build(lines, [single]) : null
                : PurchasePlanner.Recommend(lines, all);

            if (plan is null || plan.Suppliers.Count == 0)
            {
                return Result<QuotationResultDto>.Failure(AppErrors.Validation("Ainda não há proposta para comprar."));
            }

            quotation.Close(plan, clock.UtcNow);
            var messages = new List<SupplierMessageDto>();

            foreach (var listed in all)
            {
                var bid = (await bids.FindAsync(listed.Id, cancellationToken))!;

                if (plan.Suppliers.FirstOrDefault(supplier => supplier.BidId == bid.Id) is not { } won)
                {
                    bid.Lose();
                    continue;
                }

                var text = OrderText(store.Name, quotation.Title, lines, won, bid.Terms);
                bid.Win(text);
                messages.Add(await SendAsync(bid, text, cancellationToken));
            }

            await unitOfWork.SaveChangesAsync(cancellationToken);
            return new QuotationResultDto(await ToDtoAsync(quotation, cancellationToken), messages);
        });

    public Task<Result<QuotationDto>> CancelAsync(Guid establishmentId, Guid quotationId, CancellationToken cancellationToken) =>
        Guarded.RunAsync<QuotationDto>(async () =>
        {
            var quotation = await quotations.FirstOrDefaultAsync(item => item.Id == quotationId && item.EstablishmentId == establishmentId, cancellationToken);

            if (quotation is null)
            {
                return Result<QuotationDto>.Failure(NotFound);
            }

            quotation.Cancel(clock.UtcNow);

            foreach (var listed in await BidsOfAsync(quotation.Id, cancellationToken))
            {
                (await bids.FindAsync(listed.Id, cancellationToken))!.Lose();
            }

            await unitOfWork.SaveChangesAsync(cancellationToken);
            return await ToDtoAsync(quotation, cancellationToken);
        });

    /// <summary>One more round with a supplier that had finished.</summary>
    public Task<Result<QuotationResultDto>> ReopenAsync(Guid establishmentId, Guid bidId, CancellationToken cancellationToken) =>
        Guarded.RunAsync<QuotationResultDto>(async () =>
        {
            var bid = await bids.FirstOrDefaultAsync(item => item.Id == bidId && item.EstablishmentId == establishmentId, cancellationToken);
            var quotation = bid is null ? null : await quotations.FindAsync(bid.QuotationId, cancellationToken);

            if (bid is null || quotation is null)
            {
                return Result<QuotationResultDto>.Failure(NotFound);
            }

            if (!quotation.AcceptsPrices(clock.UtcNow))
            {
                return Result<QuotationResultDto>.Failure(AppErrors.Validation("O prazo desta cotação já acabou."));
            }

            bid.Reopen();
            var ask = Negotiation.BuildAsk(bid, await BidsOfAsync(quotation.Id, cancellationToken), quotation.MayMentionCompetition);

            if (ask is null)
            {
                return Result<QuotationResultDto>.Failure(AppErrors.Validation("Não há como pedir um preço menor nesta proposta."));
            }

            bid.SetAsk(ask);
            var message = await SendAsync(bid, NoticeText(bid), cancellationToken);
            bid.MarkNoticed(clock.UtcNow);
            await unitOfWork.SaveChangesAsync(cancellationToken);
            return new QuotationResultDto(await ToDtoAsync(quotation, cancellationToken), [message]);
        });

    public async Task<Result<SupplierDocumentDto>> DocumentAsync(Guid establishmentId, Guid bidId, CancellationToken cancellationToken)
    {
        var bid = await bids.FirstOrDefaultAsync(item => item.Id == bidId && item.EstablishmentId == establishmentId, cancellationToken);

        return bid?.Document is null
            ? Result<SupplierDocumentDto>.Failure(NotFound)
            : new SupplierDocumentDto(bid.Document, bid.DocumentType!, bid.DocumentName!);
    }

    public async Task<Result<SupplierPageDto>> PageAsync(string token, CancellationToken cancellationToken)
    {
        var (bid, quotation) = await ByTokenAsync(token, cancellationToken);
        return bid is null || quotation is null ? Result<SupplierPageDto>.Failure(NotFound) : await PageOfAsync(bid, quotation, cancellationToken);
    }

    public Task<Result<SupplierPageDto>> SubmitAsync(string token, SubmitBidRequest request, string fileName, byte[] document, CancellationToken cancellationToken) =>
        ChangeAsync(token, async (bid, quotation) =>
        {
            if (document.Length > SupplierDocument.MaxBytes)
            {
                return AppErrors.Validation("O arquivo precisa ter até 5 MB.");
            }

            var type = SupplierDocument.TypeOf(document, fileName);

            if (type is null)
            {
                return AppErrors.Validation("Anexe o orçamento em PDF, Excel (.xlsx), CSV, XML ou foto (JPG/PNG).");
            }

            var lines = quotation.Lines;
            var prices = Prices(request.Prices);

            if (prices.Keys.Any(id => lines.All(line => line.Id != id)))
            {
                return AppErrors.Validation("Há um item que não está nesta cotação.");
            }

            var read = await SupplierDocument.LinesAsync(document, type, pdf, cancellationToken);
            bid.Submit(prices, new BidTerms(request.FreightInCents, request.DeliveryDays, request.PaymentDays, request.MinimumOrderInCents, request.Notes),
                Path.GetFileName(fileName), type, document, SupplierDocument.Check(read, lines, prices), clock.UtcNow);
            return null;
        }, cancellationToken);

    public Task<Result<SupplierPageDto>> CounterAsync(string token, CounterRequest request, CancellationToken cancellationToken) =>
        ChangeAsync(token, (bid, _) =>
        {
            bid.Answer(Prices(request.Prices), request.IsFinal, clock.UtcNow);
            return Task.FromResult<Error?>(null);
        }, cancellationToken);

    public Task<Result<SupplierPageDto>> DeclineAsync(string token, CancellationToken cancellationToken) =>
        ChangeAsync(token, (bid, _) =>
        {
            bid.Decline(clock.UtcNow);
            return Task.FromResult<Error?>(null);
        }, cancellationToken);

    private Task<Result<SupplierPageDto>> ChangeAsync(string token, Func<QuotationBid, Quotation, Task<Error?>> change, CancellationToken cancellationToken) =>
        Guarded.RunAsync<SupplierPageDto>(async () =>
        {
            var (bid, quotation) = await ByTokenAsync(token, cancellationToken);

            if (bid is null || quotation is null)
            {
                return Result<SupplierPageDto>.Failure(NotFound);
            }

            if (!quotation.AcceptsPrices(clock.UtcNow))
            {
                return Result<SupplierPageDto>.Failure(AppErrors.Validation("O prazo desta cotação já acabou."));
            }

            if (await change(bid, quotation) is { } error)
            {
                return Result<SupplierPageDto>.Failure(error);
            }

            var others = (await BidsOfAsync(quotation.Id, cancellationToken)).Where(item => item.Id != bid.Id).ToList();
            var all = others.Append(bid).ToList();
            bid.SetAsk(Negotiation.BuildAsk(bid, all, quotation.MayMentionCompetition));
            await PressOthersAsync(quotation, others, all, cancellationToken);
            await unitOfWork.SaveChangesAsync(cancellationToken);
            return await PageOfAsync(bid, quotation, cancellationToken);
        });

    /// <summary>
    /// A new price changes what can be asked from whoever is still negotiating. Who has just been undercut is
    /// called back, at most once an hour.
    /// </summary>
    private async Task PressOthersAsync(Quotation quotation, IReadOnlyList<QuotationBid> others, IReadOnlyCollection<QuotationBid> all, CancellationToken cancellationToken)
    {
        var now = clock.UtcNow;

        foreach (var listed in others.Where(item => item.Status == BidStatus.Negotiating))
        {
            var ask = Negotiation.BuildAsk(listed, all, quotation.MayMentionCompetition);
            var before = listed.CurrentAsk;

            if (ask is null || (before is not null && before.Targets.SequenceEqual(ask.Targets) && before.Message == ask.Message))
            {
                continue;
            }

            var bid = (await bids.FindAsync(listed.Id, cancellationToken))!;
            bid.SetAsk(ask);
            var lowered = before is null || ask.Targets.Any(target => before.Targets.Any(old => old.LineId == target.LineId && target.UnitPriceInCents < old.UnitPriceInCents));

            if (lowered && (bid.NoticedAt is null || now - bid.NoticedAt >= BetweenNotices))
            {
                await SendAsync(bid, NoticeText(bid), cancellationToken);
                bid.MarkNoticed(now);
            }
        }
    }

    private async Task<(QuotationBid?, Quotation?)> ByTokenAsync(string token, CancellationToken cancellationToken)
    {
        if (token is not { Length: 48 })
        {
            return (null, null);
        }

        var bid = await bids.FirstOrDefaultAsync(item => item.Token == token, cancellationToken);
        return bid is null ? (null, null) : (bid, await quotations.FirstOrDefaultAsync(item => item.Id == bid.QuotationId, cancellationToken));
    }

    private Task<IReadOnlyList<QuotationBid>> BidsOfAsync(Guid quotationId, CancellationToken cancellationToken) =>
        bids.ListAsync(bid => bid.QuotationId == quotationId, bid => bid.SupplierName, cancellationToken);

    private async Task<SupplierPageDto> PageOfAsync(QuotationBid bid, Quotation quotation, CancellationToken cancellationToken)
    {
        var store = await establishments.GetByIdAsync(quotation.EstablishmentId, cancellationToken);

        return new SupplierPageDto(
            store?.Name ?? string.Empty, bid.SupplierName, quotation.Title, quotation.AcceptsPrices(clock.UtcNow), quotation.Deadline, bid.Status, bid.Round,
            Negotiation.MaxRounds, quotation.Lines, bid.Offers, bid.Terms, bid.CurrentAsk, bid.DocumentChecks, bid.OrderText);
    }

    private async Task<QuotationDto> ToDtoAsync(Quotation quotation, CancellationToken cancellationToken)
    {
        var store = await establishments.GetByIdAsync(quotation.EstablishmentId, cancellationToken);
        var all = await BidsOfAsync(quotation.Id, cancellationToken);
        var lines = quotation.Lines;

        long TotalOf(QuotationBid bid, bool first) => bid.Offers.Sum(offer =>
            lines.FirstOrDefault(line => line.Id == offer.LineId) is { } line ? PurchasePlanner.Total(line.Quantity, first ? offer.FirstUnitPriceInCents : offer.UnitPriceInCents) : 0);

        return new QuotationDto(
            quotation.Id, quotation.Title, quotation.Status, quotation.MayMentionCompetition, quotation.CreatedAt, quotation.Deadline, lines,
            all.Select(bid => new BidDto(
                bid.Id, bid.SupplierName, bid.Phone, bid.Status, bid.Round, urls.QuotationUrl(bid.Token), InviteText(bid, quotation, store?.Name ?? string.Empty),
                bid.Offers, bid.Terms, bid.DocumentName, bid.DocumentChecks, TotalOf(bid, true), TotalOf(bid, false), bid.OrderText, bid.RespondedAt)).ToList(),
            quotation.Status == QuotationStatus.Open ? PurchasePlanner.Recommend(lines, all) : null);
    }

    private async Task<SupplierMessageDto> SendAsync(QuotationBid bid, string text, CancellationToken cancellationToken)
    {
        var sent = bid.Phone is not null && await notifier.NotifyPhoneAsync(bid.TenantId, bid.EstablishmentId, bid.Phone, text, cancellationToken);
        return new SupplierMessageDto(bid.SupplierName, bid.Phone, text, sent);
    }

    private string InviteText(QuotationBid bid, Quotation quotation, string storeName) =>
        $"Olá, {bid.SupplierName}! A loja {storeName} pede sua cotação de {quotation.Lines.Count} item(ns): {quotation.Title}.\n"
        + $"Preencha os preços e anexe seu orçamento: {urls.QuotationUrl(bid.Token)}";

    private string NoticeText(QuotationBid bid) =>
        $"Olá, {bid.SupplierName}! Temos uma nova rodada na cotação. Veja o preço que estamos pedindo: {urls.QuotationUrl(bid.Token)}";

    private static string OrderText(string storeName, string title, IReadOnlyList<QuoteLine> lines, PlanSupplier won, BidTerms terms)
    {
        static string Money(long cents) => "R$ " + (cents / 100m).ToString("0.00", CultureInfo.InvariantCulture).Replace('.', ',');

        var items = won.Items.Select(item =>
        {
            var line = lines.First(entry => entry.Id == item.LineId);
            return $"• {line.Quantity.ToString("0.###", CultureInfo.InvariantCulture).Replace('.', ',')} {line.Unit} de {line.Name} a {Money(item.UnitPriceInCents)} = {Money(item.TotalInCents)}";
        });

        var conditions = string.Join(" · ", new[]
        {
            won.FreightInCents == 0 ? "frete grátis" : $"frete {Money(won.FreightInCents)}",
            terms.DeliveryDays is { } days ? $"entrega em {days} dia(s)" : null,
            terms.PaymentDays is { } term ? $"pagamento em {term} dia(s)" : null
        }.Where(value => value is not null));

        return $"PEDIDO DE COMPRA - {storeName} ({title})\n{string.Join('\n', items)}\n{conditions}\nTotal: {Money(won.ItemsInCents + won.FreightInCents)}\nPor favor, confirme o recebimento.";
    }

    private static Dictionary<Guid, long> Prices(IReadOnlyList<PriceRequest>? prices) =>
        (prices ?? []).GroupBy(price => price.LineId).ToDictionary(group => group.Key, group => group.Last().UnitPriceInCents);
}
