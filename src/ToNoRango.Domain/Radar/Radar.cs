using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Primitives;

namespace ToNoRango.Domain.Radar;

// O Radar é dado da plataforma (não de uma loja): por isso nenhuma destas entidades tem TenantId nem filtro de tenant.

/// <summary>Produto monitorado: o EAN e o preço de referência do site/BEES contra o qual cada oferta é comparada.</summary>
public sealed class RadarProduct : AggregateRoot
{
    public string Name { get; private set; } = string.Empty;
    public string Ean { get; private set; } = string.Empty;

    /// <summary>Preço por unidade no site/BEES, em centavos.</summary>
    public long ReferencePriceInCents { get; private set; }

    /// <summary>Unidades por fardo/caixa, para calcular a economia por fardo.</summary>
    public int UnitsPerPack { get; private set; } = 1;

    public bool IsActive { get; private set; } = true;
    public DateTimeOffset UpdatedAt { get; private set; }

    private RadarProduct() { }

    public RadarProduct(string name, string ean, long referencePriceInCents, int unitsPerPack, DateTimeOffset now)
    {
        Id = GuidV7.New();
        Update(name, ean, referencePriceInCents, unitsPerPack, true, now);
    }

    public void Update(string name, string ean, long referencePriceInCents, int unitsPerPack, bool isActive, DateTimeOffset now)
    {
        Name = Ensure.MaxLength(Ensure.NotNullOrWhiteSpace(name, nameof(Name)), 160, nameof(Name));
        Ean = Ensure.MaxLength(Ensure.NotNullOrWhiteSpace(new string(ean.Where(char.IsDigit).ToArray()), nameof(Ean)), 14, nameof(Ean));
        ReferencePriceInCents = referencePriceInCents > 0 ? referencePriceInCents : throw new ArgumentException("O preço de referência precisa ser maior que zero.", nameof(referencePriceInCents));
        UnitsPerPack = unitsPerPack is > 0 and <= 1000 ? unitsPerPack : throw new ArgumentException("Unidades por fardo inválidas.", nameof(unitsPerPack));
        IsActive = isActive;
        UpdatedAt = now;
    }
}

public enum RadarMarketKind
{
    /// <summary>Endpoint público / e-commerce consultado por EAN e CEP.</summary>
    Online = 1,

    /// <summary>Encarte digital lido por visão/IA e enviado já estruturado.</summary>
    Flyer = 2,

    /// <summary>Preço vindo de uma NFC-e bipada.</summary>
    Receipt = 3,
}

/// <summary>Mercado/atacarejo observado, com o circuit breaker da coleta.</summary>
public sealed class RadarMarket : AggregateRoot
{
    public string Name { get; private set; } = string.Empty;
    public string City { get; private set; } = string.Empty;
    public RadarMarketKind Kind { get; private set; }

    /// <summary>Só para <see cref="RadarMarketKind.Online"/>: URL com {ean} e {cep}. Ex.: https://loja.exemplo/api/preco?ean={ean}&amp;cep={cep}.</summary>
    public string? CollectUrlTemplate { get; private set; }

    /// <summary>Caminho do preço no JSON de resposta, separado por ponto. Ex.: data.price.</summary>
    public string? PricePath { get; private set; }

    /// <summary>CEP âncora da região do mercado.</summary>
    public string? AnchorPostalCode { get; private set; }

    public string? FlyerUrl { get; private set; }
    public bool IsActive { get; private set; } = true;
    public int ConsecutiveFailures { get; private set; }
    public DateTimeOffset? PausedUntil { get; private set; }
    public DateTimeOffset? LastCollectedAt { get; private set; }
    public string? LastProblem { get; private set; }

    private RadarMarket() { }

    public RadarMarket(string name, string city, RadarMarketKind kind, string? collectUrlTemplate, string? pricePath, string? anchorPostalCode, string? flyerUrl)
    {
        Id = GuidV7.New();
        Update(name, city, kind, collectUrlTemplate, pricePath, anchorPostalCode, flyerUrl, true);
    }

    public void Update(string name, string city, RadarMarketKind kind, string? collectUrlTemplate, string? pricePath, string? anchorPostalCode, string? flyerUrl, bool isActive)
    {
        Name = Ensure.MaxLength(Ensure.NotNullOrWhiteSpace(name, nameof(Name)), 120, nameof(Name));
        City = Ensure.MaxLength(Ensure.NotNullOrWhiteSpace(city, nameof(City)), 80, nameof(City));
        Kind = kind;
        CollectUrlTemplate = string.IsNullOrWhiteSpace(collectUrlTemplate) ? null : Ensure.MaxLength(collectUrlTemplate.Trim(), 500, nameof(CollectUrlTemplate));
        PricePath = string.IsNullOrWhiteSpace(pricePath) ? null : Ensure.MaxLength(pricePath.Trim(), 120, nameof(PricePath));
        AnchorPostalCode = string.IsNullOrWhiteSpace(anchorPostalCode) ? null : new string(anchorPostalCode.Where(char.IsDigit).ToArray());
        FlyerUrl = string.IsNullOrWhiteSpace(flyerUrl) ? null : Ensure.MaxLength(flyerUrl.Trim(), 500, nameof(FlyerUrl));
        IsActive = isActive;
    }

    public bool IsAvailable(DateTimeOffset now) => IsActive && (PausedUntil is null || PausedUntil <= now);

    public void RecordSuccess(DateTimeOffset now)
    {
        ConsecutiveFailures = 0;
        PausedUntil = null;
        LastProblem = null;
        LastCollectedAt = now;
    }

    /// <summary>Circuit breaker: 403/429 pausam o mercado de imediato; outras falhas pausam após 3 seguidas.</summary>
    public void RecordFailure(string problem, bool blocked, DateTimeOffset now)
    {
        ConsecutiveFailures++;
        LastProblem = problem.Length > 200 ? problem[..200] : problem;
        LastCollectedAt = now;

        if (blocked || ConsecutiveFailures >= 3)
        {
            var minutes = Math.Min(15 * Math.Pow(2, Math.Min(ConsecutiveFailures - 1, 4)), 240);
            PausedUntil = now.AddMinutes(blocked ? Math.Max(minutes, 60) : minutes);
        }
    }

    public void Resume()
    {
        ConsecutiveFailures = 0;
        PausedUntil = null;
        LastProblem = null;
    }
}

/// <summary>Histórico de preço observado de um produto num mercado.</summary>
public sealed class RadarOffer : AggregateRoot
{
    public Guid ProductId { get; private set; }
    public Guid MarketId { get; private set; }
    public long PriceInCents { get; private set; }
    public string Source { get; private set; } = string.Empty;
    public DateTimeOffset CollectedAt { get; private set; }

    private RadarOffer() { }

    public RadarOffer(Guid productId, Guid marketId, long priceInCents, string source, DateTimeOffset now)
    {
        Id = GuidV7.New();
        ProductId = productId;
        MarketId = marketId;
        PriceInCents = priceInCents;
        Source = Ensure.MaxLength(source, 40, nameof(Source));
        CollectedAt = now;
    }
}

/// <summary>Oferta abaixo da referência. O reconhecimento para o alarme sonoro e o debounce de 12h olham esta linha.</summary>
public sealed class RadarAlert : AggregateRoot
{
    public Guid ProductId { get; private set; }
    public Guid MarketId { get; private set; }
    public long PriceInCents { get; private set; }
    public long ReferencePriceInCents { get; private set; }
    public int UnitsPerPack { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }
    public DateTimeOffset? AcknowledgedAt { get; private set; }
    public DateTimeOffset? DispatchedAt { get; private set; }

    public long SavingPerUnitInCents => ReferencePriceInCents - PriceInCents;
    public long SavingPerPackInCents => SavingPerUnitInCents * UnitsPerPack;

    private RadarAlert() { }

    public RadarAlert(RadarProduct product, Guid marketId, long priceInCents, DateTimeOffset now)
    {
        Id = GuidV7.New();
        ProductId = product.Id;
        MarketId = marketId;
        PriceInCents = priceInCents;
        ReferencePriceInCents = product.ReferencePriceInCents;
        UnitsPerPack = product.UnitsPerPack;
        CreatedAt = now;
    }

    public void Acknowledge(DateTimeOffset now) => AcknowledgedAt ??= now;

    public void MarkDispatched(DateTimeOffset now) => DispatchedAt ??= now;
}

public enum RadarDispatchStatus
{
    Pending = 1,
    Sent = 2,
    Failed = 3,
}

/// <summary>Um envio de WhatsApp de um alerta para uma loja cliente: a fila anti-ban e o controle de quem já recebeu.</summary>
public sealed class RadarDispatch : AggregateRoot
{
    public Guid AlertId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public string Phone { get; private set; } = string.Empty;
    public string Text { get; private set; } = string.Empty;
    public RadarDispatchStatus Status { get; private set; } = RadarDispatchStatus.Pending;
    public int Attempts { get; private set; }
    public string? Problem { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }
    public DateTimeOffset? SentAt { get; private set; }

    private RadarDispatch() { }

    public RadarDispatch(Guid alertId, Guid establishmentId, string phone, string text, DateTimeOffset now)
    {
        Id = GuidV7.New();
        AlertId = alertId;
        EstablishmentId = establishmentId;
        Phone = phone;
        Text = text;
        CreatedAt = now;
    }

    public void MarkSent(DateTimeOffset now)
    {
        Status = RadarDispatchStatus.Sent;
        SentAt = now;
        Attempts++;
        Problem = null;
    }

    /// <summary>Falhou: tenta de novo até 3 vezes, depois desiste.</summary>
    public void MarkFailed(string problem)
    {
        Attempts++;
        Problem = problem.Length > 200 ? problem[..200] : problem;
        Status = Attempts >= 3 ? RadarDispatchStatus.Failed : RadarDispatchStatus.Pending;
    }
}

/// <summary>
/// Compra que a loja fez a partir da aba Compras (BEES, Zé ou outro). Esta sim é da loja: alimenta o BI de
/// economia e lucro. A economia é contra o preço de referência do produto no momento da compra.
/// </summary>
public sealed class RadarPurchase : AggregateRoot
{
    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public string ProductName { get; private set; } = string.Empty;
    public string Ean { get; private set; } = string.Empty;
    public string Source { get; private set; } = string.Empty;
    public int Quantity { get; private set; }

    /// <summary>Preço pago por unidade.</summary>
    public long UnitPriceInCents { get; private set; }

    /// <summary>Preço de referência (site/BEES) por unidade na hora da compra.</summary>
    public long ReferencePriceInCents { get; private set; }

    /// <summary>Preço de venda por unidade; vem do cardápio pelo EAN ou do que a loja informou.</summary>
    public long? SalePriceInCents { get; private set; }

    public DateTimeOffset CreatedAt { get; private set; }

    private RadarPurchase() { }

    public RadarPurchase(Guid tenantId, Guid establishmentId, string productName, string ean, string source, int quantity, long unitPriceInCents, long referencePriceInCents, long? salePriceInCents, DateTimeOffset now)
    {
        Id = GuidV7.New();
        TenantId = Ensure.NotEmpty(tenantId, nameof(TenantId));
        EstablishmentId = Ensure.NotEmpty(establishmentId, nameof(EstablishmentId));
        ProductName = Ensure.MaxLength(Ensure.NotNullOrWhiteSpace(productName, nameof(ProductName)), 160, nameof(ProductName));
        Ean = Ensure.MaxLength(ean ?? string.Empty, 14, nameof(Ean));
        Source = Ensure.MaxLength(Ensure.NotNullOrWhiteSpace(source, nameof(Source)), 40, nameof(Source));
        Quantity = quantity is > 0 and <= 100000 ? quantity : throw new ArgumentException("Quantidade inválida.", nameof(quantity));
        UnitPriceInCents = unitPriceInCents > 0 ? unitPriceInCents : throw new ArgumentException("Informe o preço pago.", nameof(unitPriceInCents));
        ReferencePriceInCents = referencePriceInCents;
        SalePriceInCents = salePriceInCents is > 0 ? salePriceInCents : null;
        CreatedAt = now;
    }
}
