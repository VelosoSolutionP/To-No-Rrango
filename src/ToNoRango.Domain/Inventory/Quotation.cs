using System.Text.Json;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Primitives;

namespace ToNoRango.Domain.Inventory;

public enum QuotationStatus
{
    Open = 1,
    Closed = 2,
    Cancelled = 3
}

public enum BidStatus
{
    Invited = 1,
    Negotiating = 2,
    Final = 3,
    Declined = 4,
    Won = 5,
    Lost = 6
}

public sealed record QuoteLine(Guid Id, Guid? StockItemId, string Name, string Unit, decimal Quantity);

/// <summary>The price one supplier gave for one line: the first one and the one that holds now.</summary>
public sealed record BidOffer(Guid LineId, long UnitPriceInCents, long FirstUnitPriceInCents);

public sealed record BidTerms(long FreightInCents, int? DeliveryDays, int? PaymentDays, long MinimumOrderInCents, string? Notes);

public sealed record AskTarget(Guid LineId, long UnitPriceInCents);

public sealed record Ask(IReadOnlyList<AskTarget> Targets, string Message);

public enum DocumentVerdict
{
    Confirmed = 1,
    Differs = 2,
    NotFound = 3,
    Unreadable = 4
}

public sealed record DocumentCheckLine(Guid LineId, DocumentVerdict Verdict, long? DocumentPriceInCents);

/// <summary>A list of what the store needs to buy, sent to several suppliers.</summary>
public sealed class Quotation : AggregateRoot
{
    public const int MaxLines = 60;

    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public string Title { get; private set; } = string.Empty;
    public QuotationStatus Status { get; private set; }
    /// <summary>Whether the negotiation may say that another supplier offered something better, only when it is true.</summary>
    public bool MayMentionCompetition { get; private set; }
    public string LinesJson { get; private set; } = "[]";
    public DateTimeOffset Deadline { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }
    public DateTimeOffset? ClosedAt { get; private set; }
    /// <summary>What was bought when the quotation was closed, freight included.</summary>
    public long BoughtInCents { get; private set; }
    /// <summary>Difference between each supplier's first price and the price actually bought. Only closed purchases count.</summary>
    public long SavedInCents { get; private set; }

    private Quotation() { }

    public Quotation(Guid tenantId, Guid establishmentId, string title, IReadOnlyList<QuoteLine> lines, int hours, bool mayMentionCompetition, DateTimeOffset now)
    {
        if (lines.Count is 0 or > MaxLines)
        {
            throw new ArgumentException($"A cotação precisa ter de 1 a {MaxLines} itens.", nameof(lines));
        }

        if (lines.Any(line => line.Quantity <= 0 || line.Quantity > 1_000_000))
        {
            throw new ArgumentException("Informe a quantidade de cada item.", nameof(lines));
        }

        if (hours is < 1 or > 24 * 30)
        {
            throw new ArgumentException("O prazo deve ficar entre 1 hora e 30 dias.", nameof(hours));
        }

        Id = GuidV7.New();
        TenantId = Ensure.NotEmpty(tenantId, nameof(TenantId));
        EstablishmentId = Ensure.NotEmpty(establishmentId, nameof(EstablishmentId));
        Title = Ensure.MaxLength(Ensure.NotNullOrWhiteSpace(title, nameof(Title)).Trim(), 120, nameof(Title));
        LinesJson = JsonSerializer.Serialize(lines
            .Select(line => line with
            {
                Name = Ensure.MaxLength(Ensure.NotNullOrWhiteSpace(line.Name, nameof(line.Name)).Trim(), 120, nameof(line.Name)),
                Unit = Ensure.MaxLength(Ensure.NotNullOrWhiteSpace(line.Unit, nameof(line.Unit)).Trim(), 10, nameof(line.Unit))
            })
            .ToList());
        Status = QuotationStatus.Open;
        MayMentionCompetition = mayMentionCompetition;
        CreatedAt = now;
        Deadline = now.AddHours(hours);
    }

    public IReadOnlyList<QuoteLine> Lines => JsonSerializer.Deserialize<List<QuoteLine>>(LinesJson) ?? [];

    public bool AcceptsPrices(DateTimeOffset now) => Status == QuotationStatus.Open && now <= Deadline;

    public void Close(PurchasePlan bought, DateTimeOffset now)
    {
        Finish(QuotationStatus.Closed, now);
        BoughtInCents = bought.TotalInCents;
        SavedInCents = bought.SavedInCents;
    }

    public void Cancel(DateTimeOffset now) => Finish(QuotationStatus.Cancelled, now);

    private void Finish(QuotationStatus status, DateTimeOffset now)
    {
        if (Status != QuotationStatus.Open)
        {
            throw new InvalidOperationException("Esta cotação já foi encerrada.");
        }

        Status = status;
        ClosedAt = now;
    }
}

/// <summary>One supplier inside a quotation. The token is the only key of the supplier's page.</summary>
public sealed class QuotationBid : AggregateRoot
{
    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public Guid QuotationId { get; private set; }
    public Guid SupplierId { get; private set; }
    public string SupplierName { get; private set; } = string.Empty;
    public string? Phone { get; private set; }
    public string Token { get; private set; } = string.Empty;
    public BidStatus Status { get; private set; }
    /// <summary>How many counter-offers the supplier has already answered.</summary>
    public int Round { get; private set; }
    public string OffersJson { get; private set; } = "[]";
    public long FreightInCents { get; private set; }
    public int? DeliveryDays { get; private set; }
    public int? PaymentDays { get; private set; }
    public long MinimumOrderInCents { get; private set; }
    public string? Notes { get; private set; }
    public string? AskJson { get; private set; }
    public string? DocumentName { get; private set; }
    public string? DocumentType { get; private set; }
    public byte[]? Document { get; private set; }
    public string DocumentChecksJson { get; private set; } = "[]";
    public string? OrderText { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }
    public DateTimeOffset? RespondedAt { get; private set; }
    public DateTimeOffset? NoticedAt { get; private set; }

    private QuotationBid() { }

    public QuotationBid(Guid tenantId, Guid establishmentId, Guid quotationId, Guid supplierId, string supplierName, string? phone, string token, DateTimeOffset now)
    {
        Id = GuidV7.New();
        TenantId = Ensure.NotEmpty(tenantId, nameof(TenantId));
        EstablishmentId = Ensure.NotEmpty(establishmentId, nameof(EstablishmentId));
        QuotationId = Ensure.NotEmpty(quotationId, nameof(QuotationId));
        SupplierId = Ensure.NotEmpty(supplierId, nameof(SupplierId));
        SupplierName = Ensure.MaxLength(Ensure.NotNullOrWhiteSpace(supplierName, nameof(SupplierName)), 160, nameof(SupplierName));
        Phone = string.IsNullOrWhiteSpace(phone) ? null : phone.Trim();
        Token = Ensure.NotNullOrWhiteSpace(token, nameof(Token));
        Status = BidStatus.Invited;
        CreatedAt = now;
    }

    public IReadOnlyList<BidOffer> Offers => JsonSerializer.Deserialize<List<BidOffer>>(OffersJson) ?? [];

    public Ask? CurrentAsk => AskJson is null ? null : JsonSerializer.Deserialize<Ask>(AskJson);

    public IReadOnlyList<DocumentCheckLine> DocumentChecks => JsonSerializer.Deserialize<List<DocumentCheckLine>>(DocumentChecksJson) ?? [];

    public BidTerms Terms => new(FreightInCents, DeliveryDays, PaymentDays, MinimumOrderInCents, Notes);

    /// <summary>A proposal that can still be bought from.</summary>
    public bool HasLiveOffer => Status is BidStatus.Negotiating or BidStatus.Final or BidStatus.Won && Offers.Count > 0;

    public void Submit(IReadOnlyDictionary<Guid, long> prices, BidTerms terms, string documentName, string documentType, byte[] document, IReadOnlyList<DocumentCheckLine> checks, DateTimeOffset now)
    {
        if (Status != BidStatus.Invited)
        {
            throw new InvalidOperationException("A proposta já foi enviada.");
        }

        if (prices.Count == 0)
        {
            throw new ArgumentException("Informe o preço de pelo menos um item.", nameof(prices));
        }

        if (prices.Values.Any(price => price is <= 0 or > 100_000_000))
        {
            throw new ArgumentException("Há um preço inválido.", nameof(prices));
        }

        if (terms.FreightInCents is < 0 or > 100_000_000 || terms.MinimumOrderInCents is < 0 or > 1_000_000_000
            || terms.DeliveryDays is < 0 or > 365 || terms.PaymentDays is < 0 or > 365)
        {
            throw new ArgumentException("Confira frete, prazos e pedido mínimo.", nameof(terms));
        }

        if (document.Length == 0)
        {
            throw new ArgumentException("Anexe o seu orçamento ou tabela de preços.", nameof(document));
        }

        OffersJson = JsonSerializer.Serialize(prices.Select(price => new BidOffer(price.Key, price.Value, price.Value)).ToList());
        FreightInCents = terms.FreightInCents;
        DeliveryDays = terms.DeliveryDays;
        PaymentDays = terms.PaymentDays;
        MinimumOrderInCents = terms.MinimumOrderInCents;
        Notes = string.IsNullOrWhiteSpace(terms.Notes) ? null : Ensure.MaxLength(terms.Notes.Trim(), 500, nameof(terms.Notes));
        DocumentName = documentName.Length > 120 ? documentName[^120..] : documentName;
        DocumentType = documentType;
        Document = document;
        DocumentChecksJson = JsonSerializer.Serialize(checks);
        Status = BidStatus.Negotiating;
        RespondedAt = now;
    }

    /// <summary>The supplier answers a counter-offer. Prices can only stay or go down.</summary>
    public void Answer(IReadOnlyDictionary<Guid, long> prices, bool isFinal, DateTimeOffset now)
    {
        if (Status != BidStatus.Negotiating)
        {
            throw new InvalidOperationException("A negociação desta proposta já terminou.");
        }

        var offers = Offers;

        if (prices.Any(price => offers.All(offer => offer.LineId != price.Key)))
        {
            throw new ArgumentException("Há um item que não estava na sua proposta.", nameof(prices));
        }

        if (offers.Any(offer => prices.TryGetValue(offer.LineId, out var price) && (price <= 0 || price > offer.UnitPriceInCents)))
        {
            throw new ArgumentException("O novo preço não pode ser maior que o que você já ofereceu.", nameof(prices));
        }

        var asked = CurrentAsk?.Targets ?? [];
        var updated = offers
            .Select(offer => prices.TryGetValue(offer.LineId, out var price) ? offer with { UnitPriceInCents = price } : offer)
            .ToList();
        OffersJson = JsonSerializer.Serialize(updated);
        Round++;
        RespondedAt = now;

        var metEverything = asked.Count > 0 && asked.All(target => updated.Any(offer => offer.LineId == target.LineId && offer.UnitPriceInCents <= target.UnitPriceInCents));

        if (isFinal || metEverything || Round >= Negotiation.MaxRounds)
        {
            Finish();
        }
    }

    public void SetAsk(Ask? ask)
    {
        if (Status != BidStatus.Negotiating)
        {
            return;
        }

        if (ask is null)
        {
            Finish();
            return;
        }

        AskJson = JsonSerializer.Serialize(ask);
    }

    /// <summary>The store wants one more try after the supplier had finished.</summary>
    public void Reopen()
    {
        if (Status != BidStatus.Final)
        {
            throw new InvalidOperationException("Só dá para pedir nova rodada de uma proposta encerrada.");
        }

        Status = BidStatus.Negotiating;
        Round = Negotiation.MaxRounds - 1;
    }

    public void Decline(DateTimeOffset now)
    {
        if (Status is not (BidStatus.Invited or BidStatus.Negotiating))
        {
            throw new InvalidOperationException("Esta proposta não pode mais ser recusada.");
        }

        Status = BidStatus.Declined;
        AskJson = null;
        RespondedAt = now;
    }

    public void Win(string orderText)
    {
        Status = BidStatus.Won;
        OrderText = orderText;
        AskJson = null;
    }

    public void Lose()
    {
        if (Status != BidStatus.Declined)
        {
            Status = BidStatus.Lost;
            AskJson = null;
        }
    }

    public void MarkNoticed(DateTimeOffset now) => NoticedAt = now;

    private void Finish()
    {
        Status = BidStatus.Final;
        AskJson = null;
    }
}

/// <summary>
/// The negotiator. It asks for a lower price in up to three rounds and only mentions what another supplier
/// offered when that is true and the store allowed it. It never reveals who, nor the rival's price.
/// </summary>
public static class Negotiation
{
    private static readonly decimal[] Steps = [0.10m, 0.06m, 0.03m];

    public static int MaxRounds => Steps.Length;

    /// <summary>From this much below the first proposal the negotiation is already worth it.</summary>
    public const decimal GoodReduction = 0.05m;

    public static Ask? BuildAsk(QuotationBid bid, IReadOnlyCollection<QuotationBid> rivals, bool mayMentionCompetition)
    {
        if (bid.Round >= MaxRounds)
        {
            return null;
        }

        var offers = bid.Offers;
        var live = rivals.Where(rival => rival.Id != bid.Id && rival.HasLiveOffer).ToList();
        var targets = new List<AskTarget>();
        var cheaperElsewhere = 0;

        foreach (var offer in offers)
        {
            var best = live
                .SelectMany(rival => rival.Offers)
                .Where(other => other.LineId == offer.LineId)
                .Select(other => (long?)other.UnitPriceInCents)
                .Min();

            if (best < offer.UnitPriceInCents)
            {
                cheaperElsewhere++;
            }

            // Without permission nothing from the others is used, not even to set the target.
            var reference = mayMentionCompetition ? Math.Min(offer.UnitPriceInCents, best ?? offer.UnitPriceInCents) : offer.UnitPriceInCents;
            var target = (long)Math.Floor(reference * (1 - Steps[bid.Round]));

            if (target >= 1 && target < offer.UnitPriceInCents)
            {
                targets.Add(new AskTarget(offer.LineId, target));
            }
        }

        if (targets.Count == 0)
        {
            return null;
        }

        var parts = new List<string>
        {
            bid.Round switch
            {
                0 => "Recebemos sua proposta, obrigado! Queremos fechar com você, mas precisamos de um preço melhor.",
                1 => "Obrigado pelo retorno. Dá para chegar mais perto?",
                _ => "Última rodada: com mais um esforço no preço encerramos a análise."
            }
        };

        if (mayMentionCompetition)
        {
            if (cheaperElsewhere > 0)
            {
                parts.Add($"Temos proposta de outro fornecedor com preço menor em {cheaperElsewhere} dos {offers.Count} item(ns) que você cotou.");
            }

            if (bid.FreightInCents > 0 && live.Any(rival => rival.FreightInCents < bid.FreightInCents))
            {
                parts.Add(live.Any(rival => rival.FreightInCents == 0)
                    ? "Também recebemos oferta com frete grátis."
                    : "Também recebemos oferta com frete menor.");
            }

            if (bid.DeliveryDays is { } days && live.Any(rival => rival.DeliveryDays < days))
            {
                parts.Add("Há quem entregue mais rápido.");
            }

            if (live.Any(rival => rival.PaymentDays > (bid.PaymentDays ?? 0)))
            {
                parts.Add("Há quem ofereça prazo maior para pagamento.");
            }
        }

        parts.Add("Veja o preço que pedimos em cada item. Aceite, mande o seu melhor valor ou avise que o atual é o final.");
        return new Ask(targets, string.Join(' ', parts));
    }
}

public sealed record PlanItem(Guid LineId, long UnitPriceInCents, long TotalInCents);

public sealed record PlanSupplier(Guid BidId, string SupplierName, IReadOnlyList<PlanItem> Items, long ItemsInCents, long FreightInCents, long MinimumOrderInCents)
{
    public bool MeetsMinimum => ItemsInCents >= MinimumOrderInCents;
}

public sealed record PurchasePlan(IReadOnlyList<PlanSupplier> Suppliers, long TotalInCents, long SavedInCents, IReadOnlyList<Guid> MissingLines)
{
    public bool MeetsMinimums => Suppliers.All(supplier => supplier.MeetsMinimum);
}

public sealed record MonthSavings(int Year, int Month, int Purchases, long BoughtInCents, long SavedInCents, decimal Percent);

/// <summary>What the negotiator saved month by month, in Brasília time.</summary>
public static class SavingsReport
{
    private static readonly TimeSpan Brasilia = TimeSpan.FromHours(-3);

    /// <summary>The newest month first; months without purchases appear with zero.</summary>
    public static IReadOnlyList<MonthSavings> ByMonth(IReadOnlyCollection<Quotation> quotations, DateTimeOffset now, int months)
    {
        var current = now.ToOffset(Brasilia);
        var first = new DateTime(current.Year, current.Month, 1);

        return Enumerable.Range(0, months)
            .Select(back => first.AddMonths(-back))
            .Select(month =>
            {
                var closed = quotations
                    .Where(item => item.Status == QuotationStatus.Closed && item.ClosedAt is { } at && at.ToOffset(Brasilia).Year == month.Year && at.ToOffset(Brasilia).Month == month.Month)
                    .ToList();
                var bought = closed.Sum(item => item.BoughtInCents);
                var saved = closed.Sum(item => item.SavedInCents);
                var percent = bought + saved == 0 ? 0 : Math.Round(saved * 100m / (bought + saved), 1);
                return new MonthSavings(month.Year, month.Month, closed.Count, bought, saved, percent);
            })
            .ToList();
    }
}

/// <summary>Where to buy: the cheapest of each item, or everything from one supplier, freight included.</summary>
public static class PurchasePlanner
{
    public static PurchasePlan? Recommend(IReadOnlyList<QuoteLine> lines, IReadOnlyCollection<QuotationBid> bids)
    {
        var live = bids.Where(bid => bid.HasLiveOffer).ToList();

        if (live.Count == 0)
        {
            return null;
        }

        var combined = Build(lines, live);
        var options = new List<PurchasePlan> { combined };
        options.AddRange(live.Select(bid => Build(lines, [bid])));

        // Never trade coverage for price: only plans that buy as many lines as the combination compete.
        return options
            .Where(plan => plan.MissingLines.Count == combined.MissingLines.Count && plan.MeetsMinimums)
            .OrderBy(plan => plan.TotalInCents)
            .ThenBy(plan => plan.Suppliers.Count)
            .FirstOrDefault() ?? combined;
    }

    /// <summary>Each line goes to the cheapest of the given proposals.</summary>
    public static PurchasePlan Build(IReadOnlyList<QuoteLine> lines, IReadOnlyCollection<QuotationBid> bids)
    {
        var chosen = new List<(QuotationBid Bid, QuoteLine Line, BidOffer Offer)>();
        var missing = new List<Guid>();

        foreach (var line in lines)
        {
            var best = bids
                .SelectMany(bid => bid.Offers.Where(offer => offer.LineId == line.Id).Select(offer => (Bid: bid, Offer: offer)))
                .OrderBy(pair => pair.Offer.UnitPriceInCents)
                .ThenBy(pair => pair.Bid.DeliveryDays ?? int.MaxValue)
                .Select(pair => ((QuotationBid, BidOffer)?)(pair.Bid, pair.Offer))
                .FirstOrDefault();

            if (best is var (bid, offer))
            {
                chosen.Add((bid, line, offer));
            }
            else
            {
                missing.Add(line.Id);
            }
        }

        var suppliers = chosen
            .GroupBy(item => item.Bid.Id)
            .Select(group =>
            {
                var bid = group.First().Bid;
                var items = group.Select(item => new PlanItem(item.Line.Id, item.Offer.UnitPriceInCents, Total(item.Line.Quantity, item.Offer.UnitPriceInCents))).ToList();
                return new PlanSupplier(bid.Id, bid.SupplierName, items, items.Sum(item => item.TotalInCents), bid.FreightInCents, bid.MinimumOrderInCents);
            })
            .ToList();

        var saved = chosen.Sum(item => Total(item.Line.Quantity, item.Offer.FirstUnitPriceInCents) - Total(item.Line.Quantity, item.Offer.UnitPriceInCents));
        return new PurchasePlan(suppliers, suppliers.Sum(supplier => supplier.ItemsInCents + supplier.FreightInCents), saved, missing);
    }

    public static long Total(decimal quantity, long unitPriceInCents) => (long)Math.Round(quantity * unitPriceInCents, MidpointRounding.AwayFromZero);
}
