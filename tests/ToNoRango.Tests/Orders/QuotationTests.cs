using System.Text;
using ToNoRango.Application.Inventory;
using ToNoRango.Domain.Inventory;

namespace ToNoRango.Tests.Orders;

public sealed class QuotationTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 3, 15, 0, 0, TimeSpan.Zero);
    private static readonly QuoteLine Meat = new(Guid.NewGuid(), null, "Carne moída", "kg", 10);
    private static readonly QuoteLine Bread = new(Guid.NewGuid(), null, "Pão brioche", "un", 100);

    private static QuotationBid Bid(string name, long meat, long bread, long freight = 0, long minimum = 0)
    {
        var bid = new QuotationBid(Guid.NewGuid(), Guid.NewGuid(), Guid.NewGuid(), Guid.NewGuid(), name, null, "token-" + name, Now);
        bid.Submit(new Dictionary<Guid, long> { [Meat.Id] = meat, [Bread.Id] = bread }, new BidTerms(freight, null, null, minimum, null), "a.csv", "text/csv", [1], [], Now);
        return bid;
    }

    [Fact]
    public void First_round_asks_below_the_best_price_around()
    {
        var mine = Bid("A", 3000, 100);
        var rival = Bid("B", 2500, 120);

        var ask = Negotiation.BuildAsk(mine, [mine, rival], mayMentionCompetition: true)!;

        Assert.Equal(2250, ask.Targets.Single(target => target.LineId == Meat.Id).UnitPriceInCents);
        Assert.Equal(90, ask.Targets.Single(target => target.LineId == Bread.Id).UnitPriceInCents);
        Assert.Contains("1 dos 2", ask.Message);
        Assert.DoesNotContain("25,00", ask.Message);
    }

    [Fact]
    public void Competition_is_never_mentioned_without_permission_or_when_it_is_not_true()
    {
        var mine = Bid("A", 2000, 90, freight: 0);
        var rival = Bid("B", 2500, 120, freight: 500);

        var closed = Negotiation.BuildAsk(rival, [mine, rival], mayMentionCompetition: false)!;
        Assert.DoesNotContain("outro fornecedor", closed.Message);
        Assert.Equal(2250, closed.Targets.Single(target => target.LineId == Meat.Id).UnitPriceInCents);
        var cheapest = Negotiation.BuildAsk(mine, [mine, rival], mayMentionCompetition: true)!.Message;
        Assert.DoesNotContain("outro fornecedor", cheapest);
        Assert.DoesNotContain("frete", cheapest);
        Assert.Contains("frete grátis", Negotiation.BuildAsk(rival, [mine, rival], mayMentionCompetition: true)!.Message);
    }

    [Fact]
    public void Prices_only_go_down_and_the_negotiation_ends_in_three_rounds()
    {
        var bid = Bid("A", 3000, 100);
        bid.SetAsk(Negotiation.BuildAsk(bid, [bid], false));

        Assert.Throws<ArgumentException>(() => bid.Answer(new Dictionary<Guid, long> { [Meat.Id] = 3100 }, false, Now));

        for (var round = 0; round < Negotiation.MaxRounds; round++)
        {
            bid.Answer(new Dictionary<Guid, long> { [Meat.Id] = 2990 - round }, false, Now);
            bid.SetAsk(Negotiation.BuildAsk(bid, [bid], false));
        }

        Assert.Equal(BidStatus.Final, bid.Status);
        Assert.Null(bid.CurrentAsk);
        Assert.Throws<InvalidOperationException>(() => bid.Answer(new Dictionary<Guid, long>(), false, Now));
    }

    [Fact]
    public void Accepting_everything_closes_the_deal()
    {
        var bid = Bid("A", 3000, 100);
        bid.SetAsk(Negotiation.BuildAsk(bid, [bid], false));

        bid.Answer(bid.CurrentAsk!.Targets.ToDictionary(target => target.LineId, target => target.UnitPriceInCents), false, Now);

        Assert.Equal(BidStatus.Final, bid.Status);
        Assert.Equal(2700, bid.Offers.Single(offer => offer.LineId == Meat.Id).UnitPriceInCents);
    }

    [Fact]
    public void Plan_splits_the_purchase_only_when_it_pays_after_freight_and_minimum()
    {
        var a = Bid("A", 2000, 120);
        var b = Bid("B", 2600, 80);
        var split = PurchasePlanner.Recommend([Meat, Bread], [a, b])!;

        Assert.Equal(2, split.Suppliers.Count);
        Assert.Equal(28000, split.TotalInCents);

        var expensive = Bid("B", 2600, 80, freight: 9000);
        var single = PurchasePlanner.Recommend([Meat, Bread], [a, expensive])!;
        Assert.Equal("A", Assert.Single(single.Suppliers).SupplierName);

        var demanding = Bid("B", 2600, 80, minimum: 50000);
        Assert.Equal("A", Assert.Single(PurchasePlanner.Recommend([Meat, Bread], [a, demanding])!.Suppliers).SupplierName);
    }

    [Fact]
    public void Savings_count_only_closed_purchases_in_their_month()
    {
        var bid = Bid("A", 3000, 100);
        bid.SetAsk(Negotiation.BuildAsk(bid, [bid], false));
        bid.Answer(bid.CurrentAsk!.Targets.ToDictionary(target => target.LineId, target => target.UnitPriceInCents), false, Now);
        var bought = new Quotation(Guid.NewGuid(), Guid.NewGuid(), "Semana", [Meat, Bread], 48, false, Now);
        var open = new Quotation(Guid.NewGuid(), Guid.NewGuid(), "Aberta", [Meat], 48, false, Now);
        // 01:00 UTC on the 1st is still the previous month in Brasília.
        bought.Close(PurchasePlanner.Recommend([Meat, Bread], [bid])!, new DateTimeOffset(2027, 1, 1, 1, 0, 0, TimeSpan.Zero));

        var months = SavingsReport.ByMonth([bought, open], new DateTimeOffset(2027, 1, 10, 12, 0, 0, TimeSpan.Zero), 3);

        Assert.Equal(0, months[0].Purchases);
        Assert.Equal((2026, 12, 1), (months[1].Year, months[1].Month, months[1].Purchases));
        Assert.Equal(4000, months[1].SavedInCents);
        Assert.Equal(36000, months[1].BoughtInCents);
        Assert.Equal(10m, months[1].Percent);
    }

    [Fact]
    public async Task Document_is_checked_against_the_typed_prices()
    {
        var csv = Encoding.UTF8.GetBytes("produto;preco\nCARNE MOIDA 1kg;R$ 29,90\nPao brioche unidade;1,10\n");
        var lines = await SupplierDocument.LinesAsync(csv, SupplierDocument.TypeOf(csv, "t.csv")!, new NoPdf(), CancellationToken.None);

        var checks = SupplierDocument.Check(lines, [Meat, Bread], new Dictionary<Guid, long> { [Meat.Id] = 2990, [Bread.Id] = 90 });

        Assert.Equal(DocumentVerdict.Confirmed, checks[0].Verdict);
        Assert.Equal(DocumentVerdict.Differs, checks[1].Verdict);
        Assert.Equal(110, checks[1].DocumentPriceInCents);
        Assert.Equal(DocumentVerdict.Unreadable, SupplierDocument.Check(null, [Meat], new Dictionary<Guid, long> { [Meat.Id] = 1 })[0].Verdict);
    }

    [Fact]
    public void Unknown_files_are_refused()
    {
        Assert.Null(SupplierDocument.TypeOf("MZ\0\0binary"u8.ToArray(), "a.exe"));
        Assert.Null(SupplierDocument.TypeOf("<html>"u8.ToArray(), "a.html"));
        Assert.Equal("application/pdf", SupplierDocument.TypeOf("%PDF-1.7"u8.ToArray(), "x"));
    }

    private sealed class NoPdf : IPdfText
    {
        public Task<string?> ExtractAsync(byte[] pdf, CancellationToken cancellationToken) => Task.FromResult<string?>(null);
    }
}
