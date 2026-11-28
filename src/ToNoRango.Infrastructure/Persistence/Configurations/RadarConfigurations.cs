using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using ToNoRango.Domain.Radar;

namespace ToNoRango.Infrastructure.Persistence.Configurations;

public sealed class RadarProductConfiguration : IEntityTypeConfiguration<RadarProduct>
{
    public void Configure(EntityTypeBuilder<RadarProduct> builder)
    {
        builder.ToTable("products", "radar");
        builder.HasKey(product => product.Id);
        builder.Property(product => product.Id).ValueGeneratedNever();
        builder.Property(product => product.Name).HasMaxLength(160).IsRequired();
        builder.Property(product => product.Ean).HasMaxLength(14).IsRequired();
        builder.HasIndex(product => product.Ean).IsUnique();
    }
}

public sealed class RadarMarketConfiguration : IEntityTypeConfiguration<RadarMarket>
{
    public void Configure(EntityTypeBuilder<RadarMarket> builder)
    {
        builder.ToTable("markets", "radar");
        builder.HasKey(market => market.Id);
        builder.Property(market => market.Id).ValueGeneratedNever();
        builder.Property(market => market.Name).HasMaxLength(120).IsRequired();
        builder.Property(market => market.City).HasMaxLength(80).IsRequired();
        builder.Property(market => market.Kind).HasConversion<int>();
        builder.Property(market => market.CollectUrlTemplate).HasMaxLength(500);
        builder.Property(market => market.PricePath).HasMaxLength(120);
        builder.Property(market => market.AnchorPostalCode).HasMaxLength(8);
        builder.Property(market => market.FlyerUrl).HasMaxLength(500);
        builder.Property(market => market.LastProblem).HasMaxLength(200);
    }
}

public sealed class RadarOfferConfiguration : IEntityTypeConfiguration<RadarOffer>
{
    public void Configure(EntityTypeBuilder<RadarOffer> builder)
    {
        builder.ToTable("offers", "radar");
        builder.HasKey(offer => offer.Id);
        builder.Property(offer => offer.Id).ValueGeneratedNever();
        builder.Property(offer => offer.Source).HasMaxLength(40).IsRequired();
        builder.HasIndex(offer => new { offer.ProductId, offer.MarketId, offer.CollectedAt });
    }
}

public sealed class RadarAlertConfiguration : IEntityTypeConfiguration<RadarAlert>
{
    public void Configure(EntityTypeBuilder<RadarAlert> builder)
    {
        builder.ToTable("alerts", "radar");
        builder.HasKey(alert => alert.Id);
        builder.Property(alert => alert.Id).ValueGeneratedNever();
        builder.Ignore(alert => alert.SavingPerUnitInCents);
        builder.Ignore(alert => alert.SavingPerPackInCents);
        builder.HasIndex(alert => new { alert.ProductId, alert.MarketId, alert.CreatedAt });
        builder.HasIndex(alert => alert.CreatedAt);
    }
}

public sealed class RadarDispatchConfiguration : IEntityTypeConfiguration<RadarDispatch>
{
    public void Configure(EntityTypeBuilder<RadarDispatch> builder)
    {
        builder.ToTable("dispatches", "radar");
        builder.HasKey(dispatch => dispatch.Id);
        builder.Property(dispatch => dispatch.Id).ValueGeneratedNever();
        builder.Property(dispatch => dispatch.Phone).HasMaxLength(20).IsRequired();
        builder.Property(dispatch => dispatch.Text).HasColumnType("text").IsRequired();
        builder.Property(dispatch => dispatch.Status).HasConversion<int>();
        builder.Property(dispatch => dispatch.Problem).HasMaxLength(200);
        builder.HasIndex(dispatch => new { dispatch.AlertId, dispatch.EstablishmentId }).IsUnique();
        builder.HasIndex(dispatch => new { dispatch.Status, dispatch.CreatedAt });
    }
}

public sealed class RadarPurchaseConfiguration : IEntityTypeConfiguration<RadarPurchase>
{
    public void Configure(EntityTypeBuilder<RadarPurchase> builder)
    {
        builder.ToTable("purchases", "radar");
        builder.HasKey(purchase => purchase.Id);
        builder.Property(purchase => purchase.Id).ValueGeneratedNever();
        builder.Property(purchase => purchase.ProductName).HasMaxLength(160).IsRequired();
        builder.Property(purchase => purchase.Ean).HasMaxLength(14).IsRequired();
        builder.Property(purchase => purchase.Source).HasMaxLength(40).IsRequired();
        builder.HasIndex(purchase => new { purchase.EstablishmentId, purchase.CreatedAt });
        builder.HasIndex(purchase => purchase.TenantId);
    }
}
