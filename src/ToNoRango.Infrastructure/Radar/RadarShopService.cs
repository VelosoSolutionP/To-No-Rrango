using Microsoft.EntityFrameworkCore;
using ToNoRango.Domain.Catalog;
using ToNoRango.Domain.Establishments;
using ToNoRango.Domain.Radar;
using ToNoRango.Infrastructure.Persistence;
using ToNoRango.SharedKernel.Abstractions;

namespace ToNoRango.Infrastructure.Radar;

public sealed record RadarBuyLink(string Name, string Url);

public sealed record RadarShopItemDto(
    Guid ProductId, string Name, string Ean, decimal ReferencePrice, int UnitsPerPack,
    decimal? BestPrice, string? BestMarket, string? BestCity, decimal? SavingPerUnit, bool CheaperThanReference, decimal? SalePrice);

public sealed record RadarShopDto(IReadOnlyList<RadarBuyLink> Links, IReadOnlyList<RadarShopItemDto> Items);

public sealed record RadarPurchaseRequest(Guid ProductId, string Source, int Quantity, decimal UnitPrice, decimal? SalePrice);

public sealed record RadarPurchaseDto(Guid Id, string Product, string Source, int Quantity, decimal UnitPrice, decimal ReferencePrice, decimal Saved, decimal? Profit, DateTimeOffset CreatedAt);

public sealed record RadarSourceTotalDto(string Source, decimal Spent, decimal Saved, int Purchases);

public sealed record RadarBiDto(
    int Days, decimal Spent, decimal Saved, decimal EstimatedProfit, decimal? MarginPercent, int Purchases,
    int PurchasesWithoutSalePrice, IReadOnlyList<RadarSourceTotalDto> BySource, IReadOnlyList<RadarPurchaseDto> Recent);

/// <summary>Aba Compras: onde comprar mais barato agora, registro da compra e o BI de economia e lucro da loja.</summary>
public sealed class RadarShopService(ToNoRangoDbContext db, IClock clock)
{
    // Os distribuidores não aceitam ser abertos dentro do painel (bloqueiam iframe); por isso são links que abrem em outra aba.
    public static readonly IReadOnlyList<RadarBuyLink> Links =
    [
        new("BEES", "https://mybees.com.br/"),
        new("Zé Delivery", "https://www.ze.delivery/"),
    ];

    private static decimal Reais(long cents) => cents / 100m;

    public async Task<RadarShopDto> ShopAsync(Guid establishmentId, CancellationToken ct)
    {
        var products = await db.Set<RadarProduct>().Where(product => product.IsActive).OrderBy(product => product.Name).ToListAsync(ct);
        var markets = await db.Set<RadarMarket>().ToDictionaryAsync(market => market.Id, ct);
        var since = clock.UtcNow.AddDays(-2);
        var offers = await db.Set<RadarOffer>().Where(offer => offer.CollectedAt >= since).ToListAsync(ct);
        var sale = await SalePricesAsync(establishmentId, ct);

        var items = products.Select(product =>
        {
            // O preço mais recente de cada mercado; vale o menor entre eles.
            var best = offers.Where(offer => offer.ProductId == product.Id && markets.ContainsKey(offer.MarketId))
                .GroupBy(offer => offer.MarketId).Select(group => group.OrderByDescending(offer => offer.CollectedAt).First())
                .OrderBy(offer => offer.PriceInCents).FirstOrDefault();
            var market = best is null ? null : markets[best.MarketId];
            var saving = best is null ? (long?)null : product.ReferencePriceInCents - best.PriceInCents;

            return new RadarShopItemDto(product.Id, product.Name, product.Ean, Reais(product.ReferencePriceInCents), product.UnitsPerPack,
                best is null ? null : Reais(best.PriceInCents), market?.Name, market?.City, saving is null ? null : Reais(saving.Value), saving > 0,
                sale.TryGetValue(product.Ean, out var price) ? Reais(price) : null);
        }).OrderByDescending(item => item.CheaperThanReference).ThenByDescending(item => item.SavingPerUnit).ToList();

        return new RadarShopDto(Links, items);
    }

    /// <summary>Preço de venda atual no cardápio da loja, pelo EAN do produto.</summary>
    private async Task<Dictionary<string, long>> SalePricesAsync(Guid establishmentId, CancellationToken ct) =>
        (await db.Set<MenuItem>().Where(item => item.EstablishmentId == establishmentId && item.Barcode != null && item.IsActive)
            .Select(item => new { item.Barcode, item.PriceInCents }).ToListAsync(ct))
        .GroupBy(item => item.Barcode!).ToDictionary(group => group.Key, group => group.First().PriceInCents);

    public async Task<(bool Ok, string? Error)> RegisterAsync(Establishment establishment, RadarPurchaseRequest request, CancellationToken ct)
    {
        try
        {
            var product = await db.Set<RadarProduct>().FirstOrDefaultAsync(item => item.Id == request.ProductId, ct);

            if (product is null)
            {
                return (false, "Produto não encontrado no Radar.");
            }

            var paid = (long)Math.Round(request.UnitPrice * 100m, MidpointRounding.AwayFromZero);
            var manualSale = request.SalePrice is > 0 ? (long?)Math.Round(request.SalePrice.Value * 100m, MidpointRounding.AwayFromZero) : null;
            var sale = manualSale ?? (await SalePricesAsync(establishment.Id, ct)).GetValueOrDefault(product.Ean) switch { 0 => (long?)null, var price => price };

            db.Add(new RadarPurchase(establishment.TenantId, establishment.Id, product.Name, product.Ean, request.Source, request.Quantity, paid, product.ReferencePriceInCents, sale, clock.UtcNow));
            await db.SaveChangesAsync(ct);
            return (true, null);
        }
        catch (ArgumentException exception)
        {
            return (false, exception.Message);
        }
    }

    public async Task<bool> DeleteAsync(Guid establishmentId, Guid id, CancellationToken ct)
    {
        var purchase = await db.Set<RadarPurchase>().FirstOrDefaultAsync(item => item.Id == id && item.EstablishmentId == establishmentId, ct);

        if (purchase is null)
        {
            return false;
        }

        db.Remove(purchase);
        await db.SaveChangesAsync(ct);
        return true;
    }

    public async Task<RadarBiDto> BiAsync(Guid establishmentId, int days, CancellationToken ct)
    {
        days = Math.Clamp(days, 1, 365);
        var since = clock.UtcNow.AddDays(-days);
        var purchases = await db.Set<RadarPurchase>().Where(item => item.EstablishmentId == establishmentId && item.CreatedAt >= since)
            .OrderByDescending(item => item.CreatedAt).ToListAsync(ct);

        long Spent(RadarPurchase item) => item.UnitPriceInCents * item.Quantity;
        long Saved(RadarPurchase item) => (item.ReferencePriceInCents - item.UnitPriceInCents) * item.Quantity;
        long? Profit(RadarPurchase item) => item.SalePriceInCents is { } sale ? (sale - item.UnitPriceInCents) * item.Quantity : null;

        var withSale = purchases.Where(item => item.SalePriceInCents is not null).ToList();
        var profit = withSale.Sum(item => Profit(item)!.Value);
        var revenue = withSale.Sum(item => item.SalePriceInCents!.Value * item.Quantity);

        return new RadarBiDto(
            days,
            Reais(purchases.Sum(Spent)),
            Reais(purchases.Sum(Saved)),
            Reais(profit),
            revenue > 0 ? Math.Round(profit * 100m / revenue, 1) : null,
            purchases.Count,
            purchases.Count - withSale.Count,
            purchases.GroupBy(item => item.Source).Select(group => new RadarSourceTotalDto(group.Key, Reais(group.Sum(Spent)), Reais(group.Sum(Saved)), group.Count()))
                .OrderByDescending(item => item.Spent).ToList(),
            purchases.Take(30).Select(item => new RadarPurchaseDto(item.Id, item.ProductName, item.Source, item.Quantity, Reais(item.UnitPriceInCents),
                Reais(item.ReferencePriceInCents), Reais(Saved(item)), Profit(item) is { } value ? Reais(value) : null, item.CreatedAt)).ToList());
    }
}
