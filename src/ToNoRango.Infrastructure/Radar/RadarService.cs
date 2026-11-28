using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.EntityFrameworkCore;
using ToNoRango.Domain.Establishments;
using ToNoRango.Domain.Radar;
using ToNoRango.Infrastructure.Persistence;
using ToNoRango.SharedKernel.Abstractions;

namespace ToNoRango.Infrastructure.Radar;

public sealed class RadarOptions
{
    public const string SectionName = "Radar";

    public bool Enabled { get; set; }

    /// <summary>Tenant dono da plataforma: só ele opera o Radar no painel (a chave X-Admin-Key também vale).</summary>
    public Guid? OperatorTenantId { get; set; }

    /// <summary>Instância Evolution da plataforma que envia o "mimo". Sem ela, os alertas aparecem na tela mas nada é enviado.</summary>
    public string? InstanceName { get; set; }

    public string? ApiKey { get; set; }

    public int CollectEveryMinutes { get; set; } = 60;

    /// <summary>Intervalo mínimo entre dois alertas do mesmo produto no mesmo mercado.</summary>
    public int DebounceHours { get; set; } = 12;
}

public sealed record RadarProductRequest(string Name, string Ean, decimal ReferencePrice, int UnitsPerPack, bool IsActive = true);

public sealed record RadarMarketRequest(string Name, string City, RadarMarketKind Kind, string? CollectUrlTemplate, string? PricePath, string? AnchorPostalCode, string? FlyerUrl, bool IsActive = true);

public sealed record RadarFlyerItem(string Ean, decimal Price);

public sealed record RadarFlyerRequest(Guid MarketId, IReadOnlyList<RadarFlyerItem> Items);

public sealed record RadarReceiptRequest(Guid MarketId, string? QrUrl, string? Key);

public sealed record RadarProductDto(Guid Id, string Name, string Ean, decimal ReferencePrice, int UnitsPerPack, bool IsActive);

public sealed record RadarMarketDto(Guid Id, string Name, string City, RadarMarketKind Kind, string? CollectUrlTemplate, string? PricePath, string? AnchorPostalCode, string? FlyerUrl, bool IsActive, bool Paused, DateTimeOffset? PausedUntil, string? LastProblem, DateTimeOffset? LastCollectedAt);

public sealed record RadarOfferRowDto(Guid ProductId, string Product, string Ean, Guid MarketId, string Market, string City, decimal Price, decimal ReferencePrice, decimal SavingPerUnit, decimal SavingPerPack, bool IsCheaper, DateTimeOffset CollectedAt);

public sealed record RadarAlertDto(Guid Id, string Product, string Ean, string Market, string City, decimal Price, decimal ReferencePrice, decimal SavingPerUnit, decimal SavingPerPack, DateTimeOffset CreatedAt, bool Acknowledged, int Sent, int Pending, int Failed);

public sealed record RadarOverviewDto(
    IReadOnlyList<RadarAlertDto> Alerts,
    IReadOnlyList<RadarOfferRowDto> Comparison,
    IReadOnlyList<RadarProductDto> Products,
    IReadOnlyList<RadarMarketDto> Markets,
    int UnacknowledgedCount,
    bool DispatchConfigured);

public sealed record RadarResult(bool Ok, string? Error = null, int Created = 0);

public sealed partial class RadarService(ToNoRangoDbContext db, RadarOptions options, IClock clock)
{
    /// <summary>Formato brasileiro (1.234,56) sem depender da cultura do servidor: containers costumam rodar em modo invariante.</summary>
    private static string Money(long cents) =>
        (cents / 100m).ToString("N2", CultureInfo.InvariantCulture).Replace(",", "_").Replace(".", ",").Replace("_", ".");

    private static decimal Reais(long cents) => cents / 100m;

    public bool DispatchConfigured => !string.IsNullOrWhiteSpace(options.InstanceName);

    // ---------- cadastros ----------

    public async Task<IReadOnlyList<RadarProductDto>> ListProductsAsync(CancellationToken ct) =>
        (await db.Set<RadarProduct>().OrderBy(product => product.Name).ToListAsync(ct))
        .Select(product => new RadarProductDto(product.Id, product.Name, product.Ean, Reais(product.ReferencePriceInCents), product.UnitsPerPack, product.IsActive))
        .ToList();

    public async Task<RadarResult> SaveProductAsync(Guid? id, RadarProductRequest request, CancellationToken ct)
    {
        try
        {
            var cents = (long)Math.Round(request.ReferencePrice * 100m, MidpointRounding.AwayFromZero);
            var ean = new string((request.Ean ?? string.Empty).Where(char.IsDigit).ToArray());

            if (await db.Set<RadarProduct>().AnyAsync(product => product.Ean == ean && product.Id != id, ct))
            {
                return new RadarResult(false, "Já existe um produto monitorado com esse EAN.");
            }

            if (id is null)
            {
                db.Add(new RadarProduct(request.Name, ean, cents, request.UnitsPerPack, clock.UtcNow));
            }
            else
            {
                var product = await db.Set<RadarProduct>().FirstOrDefaultAsync(item => item.Id == id, ct);

                if (product is null)
                {
                    return new RadarResult(false, "Produto não encontrado.");
                }

                product.Update(request.Name, ean, cents, request.UnitsPerPack, request.IsActive, clock.UtcNow);
            }

            await db.SaveChangesAsync(ct);
            return new RadarResult(true);
        }
        catch (ArgumentException exception)
        {
            return new RadarResult(false, exception.Message);
        }
    }

    public async Task<RadarResult> DeleteProductAsync(Guid id, CancellationToken ct)
    {
        var product = await db.Set<RadarProduct>().FirstOrDefaultAsync(item => item.Id == id, ct);

        if (product is null)
        {
            return new RadarResult(false, "Produto não encontrado.");
        }

        // Com histórico, só desativa: o histórico e os alertas continuam apontando para ele.
        product.Update(product.Name, product.Ean, product.ReferencePriceInCents, product.UnitsPerPack, false, clock.UtcNow);
        await db.SaveChangesAsync(ct);
        return new RadarResult(true);
    }

    public async Task<RadarResult> SaveMarketAsync(Guid? id, RadarMarketRequest request, CancellationToken ct)
    {
        try
        {
            if (request.Kind == RadarMarketKind.Online && !IsSafeTemplate(request.CollectUrlTemplate))
            {
                return new RadarResult(false, "Informe a URL de coleta (https) com {ean} no endereço.");
            }

            if (id is null)
            {
                db.Add(new RadarMarket(request.Name, request.City, request.Kind, request.CollectUrlTemplate, request.PricePath, request.AnchorPostalCode, request.FlyerUrl));
            }
            else
            {
                var market = await db.Set<RadarMarket>().FirstOrDefaultAsync(item => item.Id == id, ct);

                if (market is null)
                {
                    return new RadarResult(false, "Mercado não encontrado.");
                }

                market.Update(request.Name, request.City, request.Kind, request.CollectUrlTemplate, request.PricePath, request.AnchorPostalCode, request.FlyerUrl, request.IsActive);
            }

            await db.SaveChangesAsync(ct);
            return new RadarResult(true);
        }
        catch (ArgumentException exception)
        {
            return new RadarResult(false, exception.Message);
        }
    }

    public async Task<RadarResult> ResumeMarketAsync(Guid id, CancellationToken ct)
    {
        var market = await db.Set<RadarMarket>().FirstOrDefaultAsync(item => item.Id == id, ct);

        if (market is null)
        {
            return new RadarResult(false, "Mercado não encontrado.");
        }

        market.Resume();
        await db.SaveChangesAsync(ct);
        return new RadarResult(true);
    }

    /// <summary>A URL de coleta só pode ser https e precisa levar o EAN; evita apontar o coletor para a rede interna.</summary>
    public static bool IsSafeTemplate(string? template) =>
        !string.IsNullOrWhiteSpace(template)
        && template.Contains("{ean}", StringComparison.Ordinal)
        && Uri.TryCreate(template.Replace("{ean}", "0").Replace("{cep}", "0"), UriKind.Absolute, out var uri)
        && uri.Scheme == Uri.UriSchemeHttps
        && !uri.IsLoopback
        && !uri.Host.EndsWith(".local", StringComparison.OrdinalIgnoreCase)
        && !System.Net.IPAddress.TryParse(uri.Host, out _);

    // ---------- visão da aba ----------

    public async Task<RadarOverviewDto> OverviewAsync(CancellationToken ct)
    {
        var products = await db.Set<RadarProduct>().OrderBy(product => product.Name).ToListAsync(ct);
        var markets = await db.Set<RadarMarket>().OrderBy(market => market.City).ThenBy(market => market.Name).ToListAsync(ct);
        var since = clock.UtcNow.AddHours(-24);

        var alerts = await db.Set<RadarAlert>().Where(alert => alert.CreatedAt >= since || alert.AcknowledgedAt == null)
            .OrderByDescending(alert => alert.CreatedAt).Take(60).ToListAsync(ct);
        var alertIds = alerts.Select(alert => alert.Id).ToList();
        var dispatches = await db.Set<RadarDispatch>().Where(dispatch => alertIds.Contains(dispatch.AlertId))
            .GroupBy(dispatch => new { dispatch.AlertId, dispatch.Status })
            .Select(group => new { group.Key.AlertId, group.Key.Status, Count = group.Count() })
            .ToListAsync(ct);

        int Count(Guid alertId, RadarDispatchStatus status) => dispatches.Where(row => row.AlertId == alertId && row.Status == status).Sum(row => row.Count);

        var productById = products.ToDictionary(product => product.Id);
        var marketById = markets.ToDictionary(market => market.Id);

        var alertDtos = alerts
            .Where(alert => productById.ContainsKey(alert.ProductId) && marketById.ContainsKey(alert.MarketId))
            .Select(alert =>
            {
                var product = productById[alert.ProductId];
                var market = marketById[alert.MarketId];
                return new RadarAlertDto(alert.Id, product.Name, product.Ean, market.Name, market.City, Reais(alert.PriceInCents), Reais(alert.ReferencePriceInCents),
                    Reais(alert.SavingPerUnitInCents), Reais(alert.SavingPerPackInCents), alert.CreatedAt, alert.AcknowledgedAt is not null,
                    Count(alert.Id, RadarDispatchStatus.Sent), Count(alert.Id, RadarDispatchStatus.Pending), Count(alert.Id, RadarDispatchStatus.Failed));
            })
            .ToList();

        // O preço mais recente de cada produto em cada mercado.
        var recent = await db.Set<RadarOffer>().Where(offer => offer.CollectedAt >= clock.UtcNow.AddDays(-7)).ToListAsync(ct);
        var comparison = recent
            .GroupBy(offer => new { offer.ProductId, offer.MarketId })
            .Select(group => group.OrderByDescending(offer => offer.CollectedAt).First())
            .Where(offer => productById.ContainsKey(offer.ProductId) && marketById.ContainsKey(offer.MarketId))
            .Select(offer =>
            {
                var product = productById[offer.ProductId];
                var market = marketById[offer.MarketId];
                var saving = product.ReferencePriceInCents - offer.PriceInCents;
                return new RadarOfferRowDto(product.Id, product.Name, product.Ean, market.Id, market.Name, market.City, Reais(offer.PriceInCents),
                    Reais(product.ReferencePriceInCents), Reais(saving), Reais(saving * product.UnitsPerPack), saving > 0, offer.CollectedAt);
            })
            .OrderByDescending(row => row.IsCheaper).ThenByDescending(row => row.SavingPerPack)
            .ToList();

        return new RadarOverviewDto(
            alertDtos,
            comparison,
            products.Select(product => new RadarProductDto(product.Id, product.Name, product.Ean, Reais(product.ReferencePriceInCents), product.UnitsPerPack, product.IsActive)).ToList(),
            markets.Select(market => new RadarMarketDto(market.Id, market.Name, market.City, market.Kind, market.CollectUrlTemplate, market.PricePath, market.AnchorPostalCode, market.FlyerUrl,
                market.IsActive, !market.IsAvailable(clock.UtcNow) && market.IsActive, market.PausedUntil, market.LastProblem, market.LastCollectedAt)).ToList(),
            alertDtos.Count(alert => !alert.Acknowledged),
            DispatchConfigured);
    }

    public async Task<RadarResult> AcknowledgeAsync(Guid? alertId, CancellationToken ct)
    {
        var open = await db.Set<RadarAlert>().Where(alert => alert.AcknowledgedAt == null && (alertId == null || alert.Id == alertId)).ToListAsync(ct);

        foreach (var alert in open)
        {
            alert.Acknowledge(clock.UtcNow);
        }

        await db.SaveChangesAsync(ct);
        return new RadarResult(true, null, open.Count);
    }

    // ---------- ingestão e comparação ----------

    /// <summary>
    /// Grava o preço no histórico e, se for ESTRITAMENTE menor que a referência e passar pelo debounce
    /// de 12h do par produto+mercado, abre o alerta e enfileira o envio para as lojas clientes.
    /// </summary>
    public async Task<bool> RecordPriceAsync(RadarProduct product, RadarMarket market, long priceInCents, string source, CancellationToken ct)
    {
        if (priceInCents <= 0)
        {
            return false;
        }

        var now = clock.UtcNow;
        db.Add(new RadarOffer(product.Id, market.Id, priceInCents, source, now));

        if (priceInCents >= product.ReferencePriceInCents)
        {
            await db.SaveChangesAsync(ct);
            return false;
        }

        var debounceFrom = now.AddHours(-options.DebounceHours);

        if (await db.Set<RadarAlert>().AnyAsync(alert => alert.ProductId == product.Id && alert.MarketId == market.Id && alert.CreatedAt >= debounceFrom, ct))
        {
            await db.SaveChangesAsync(ct);
            return false;
        }

        var alert = new RadarAlert(product, market.Id, priceInCents, now);
        db.Add(alert);

        if (DispatchConfigured)
        {
            var text = BuildMessage(product, market, alert);
            var stores = await db.Set<Establishment>().IgnoreQueryFilters()
                .Where(store => store.IsActive && store.WhatsApp != null && store.WhatsApp != string.Empty)
                .Select(store => new { store.Id, store.WhatsApp })
                .ToListAsync(ct);

            var seenPhones = new HashSet<string>();

            foreach (var store in stores)
            {
                var phone = NormalizePhone(store.WhatsApp);

                if (phone is not null && seenPhones.Add(phone))
                {
                    db.Add(new RadarDispatch(alert.Id, store.Id, phone, text, now));
                }
            }
        }

        await db.SaveChangesAsync(ct);
        return true;
    }

    public static string BuildMessage(RadarProduct product, RadarMarket market, RadarAlert alert) =>
        $"""
        🎁 *MIMO DO SISTEMA — ALERTA DE COMPRA BARATA!*

        🍺 *{product.Name}*
        🏪 Onde: *{market.Name} ({market.City})*
        💰 Tá saindo a: *R$ {Money(alert.PriceInCents)}* (No site/BEES tá R$ {Money(alert.ReferencePriceInCents)})
        📉 Economia real: *R$ {Money(alert.SavingPerPackInCents)} por fardo!*

        Corre pra aproveitar antes que acabe o lote! 🚀
        """;

    /// <summary>Só dígitos, com 55 na frente; telefone fixo ou curto demais não recebe.</summary>
    public static string? NormalizePhone(string? raw)
    {
        var digits = new string((raw ?? string.Empty).Where(char.IsDigit).ToArray());

        if (digits.StartsWith("55") && digits.Length is 12 or 13)
        {
            return digits;
        }

        return digits.Length is 10 or 11 ? "55" + digits : null;
    }

    /// <summary>Encarte já extraído pela visão/IA: lista de EAN e preço.</summary>
    public async Task<RadarResult> IngestFlyerAsync(RadarFlyerRequest request, CancellationToken ct)
    {
        var market = await db.Set<RadarMarket>().FirstOrDefaultAsync(item => item.Id == request.MarketId, ct);

        if (market is null)
        {
            return new RadarResult(false, "Mercado não encontrado.");
        }

        var alerts = 0;

        foreach (var item in request.Items ?? [])
        {
            var ean = new string((item.Ean ?? string.Empty).Where(char.IsDigit).ToArray());
            var product = await db.Set<RadarProduct>().FirstOrDefaultAsync(entry => entry.Ean == ean && entry.IsActive, ct);

            if (product is not null && await RecordPriceAsync(product, market, (long)Math.Round(item.Price * 100m, MidpointRounding.AwayFromZero), "encarte", ct))
            {
                alerts++;
            }
        }

        return new RadarResult(true, null, alerts);
    }

    // ---------- NFC-e (SEFAZ-MG) ----------

    [GeneratedRegex(@"\b(\d{44})\b")]
    private static partial Regex KeyPattern();

    [GeneratedRegex(@"C[oó]digo:?\s*(\d{8,14})", RegexOptions.IgnoreCase)]
    private static partial Regex CodePattern();

    [GeneratedRegex(@"Vl\.?\s*Unit\.?:?\s*(?:R\$)?\s*([\d.]+,\d{2,4})", RegexOptions.IgnoreCase)]
    private static partial Regex UnitPricePattern();

    /// <summary>Valida a chave de acesso da NFC-e (44 dígitos, UF 31 = MG, dígito verificador módulo 11).</summary>
    public static bool IsValidMinasKey(string key)
    {
        if (key.Length != 44 || !key.All(char.IsDigit) || !key.StartsWith("31"))
        {
            return false;
        }

        var weight = 2;
        var sum = 0;

        for (var index = 42; index >= 0; index--)
        {
            sum += (key[index] - '0') * weight;
            weight = weight == 9 ? 2 : weight + 1;
        }

        var remainder = sum % 11;
        var digit = remainder is 0 or 1 ? 0 : 11 - remainder;
        return digit == key[43] - '0';
    }

    /// <summary>Lê a chave (ou o QR Code) da nota bipada, abre a página pública da SEFAZ-MG e alimenta o radar com os itens monitorados.</summary>
    public async Task<RadarResult> IngestReceiptAsync(RadarReceiptRequest request, IHttpClientFactory httpFactory, CancellationToken ct)
    {
        var market = await db.Set<RadarMarket>().FirstOrDefaultAsync(item => item.Id == request.MarketId, ct);

        if (market is null)
        {
            return new RadarResult(false, "Mercado não encontrado.");
        }

        var source = request.QrUrl ?? request.Key ?? string.Empty;
        // A chave vem solta ou dentro do QR Code (…?p=<44 dígitos>|2|1|1|hash); chave colada com espaços também vale.
        var key = KeyPattern().Match(source).Groups[1].Value;

        if (key.Length == 0)
        {
            var digits = new string(source.Where(char.IsDigit).ToArray());
            key = digits.Length == 44 ? digits : string.Empty;
        }

        if (!IsValidMinasKey(key))
        {
            return new RadarResult(false, "Chave de acesso inválida: precisa ter 44 dígitos e ser de uma NFC-e de Minas Gerais.");
        }

        // Só consulta a página oficial; um QR Code adulterado não faz o servidor visitar outro endereço.
        var url = $"https://portalsped.fazenda.mg.gov.br/portalnfce/sistema/qrcode.xhtml?p={key}%7C2%7C1%7C1";
        string html;

        try
        {
            using var client = httpFactory.CreateClient("radar");
            html = await client.GetStringAsync(url, ct);
        }
        catch (HttpRequestException exception)
        {
            return new RadarResult(false, $"Não consegui abrir a nota na SEFAZ-MG ({exception.StatusCode?.ToString() ?? "sem resposta"}).");
        }

        var text = Regex.Replace(Regex.Replace(html, "<[^>]+>", " "), @"\s+", " ");
        var alerts = 0;
        var found = 0;

        // Cada item vem como "... (Código: 7891991010023) ... Vl. Unit.: 4,99": pareia pela ordem do texto.
        var codes = CodePattern().Matches(text);

        for (var index = 0; index < codes.Count; index++)
        {
            var from = codes[index].Index;
            var to = index + 1 < codes.Count ? codes[index + 1].Index : text.Length;
            var price = UnitPricePattern().Match(text[from..to]);

            if (!price.Success)
            {
                continue;
            }

            var ean = codes[index].Groups[1].Value;
            var product = await db.Set<RadarProduct>().FirstOrDefaultAsync(entry => entry.Ean == ean && entry.IsActive, ct);

            if (product is null)
            {
                continue;
            }

            found++;
            var cents = (long)Math.Round(decimal.Parse(price.Groups[1].Value.Replace(".", "").Replace(",", "."), CultureInfo.InvariantCulture) * 100m);

            if (await RecordPriceAsync(product, market, cents, "nfce", ct))
            {
                alerts++;
            }
        }

        return new RadarResult(true, found == 0 ? "A nota foi lida, mas nenhum item monitorado apareceu nela." : null, alerts);
    }

    // ---------- coleta online ----------

    /// <summary>Extrai um preço de um JSON seguindo "a.b.c"; aceita número ou texto como "12,90".</summary>
    public static long? ExtractPriceInCents(string json, string path)
    {
        try
        {
            using var document = JsonDocument.Parse(json);
            var node = document.RootElement;

            foreach (var part in path.Split('.', StringSplitOptions.RemoveEmptyEntries))
            {
                if (node.ValueKind == JsonValueKind.Array && int.TryParse(part, out var position) && position < node.GetArrayLength())
                {
                    node = node[position];
                }
                else if (node.ValueKind == JsonValueKind.Object && node.TryGetProperty(part, out var child))
                {
                    node = child;
                }
                else
                {
                    return null;
                }
            }

            decimal value;

            if (node.ValueKind == JsonValueKind.Number)
            {
                value = node.GetDecimal();
            }
            else if (node.ValueKind == JsonValueKind.String)
            {
                var raw = node.GetString()!.Replace("R$", string.Empty).Trim();
                var normalized = raw.Contains(',') ? raw.Replace(".", string.Empty).Replace(",", ".") : raw;

                if (!decimal.TryParse(normalized, NumberStyles.Number, CultureInfo.InvariantCulture, out value))
                {
                    return null;
                }
            }
            else
            {
                return null;
            }

            return value > 0 ? (long)Math.Round(value * 100m, MidpointRounding.AwayFromZero) : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    /// <summary>Uma rodada: cada mercado online disponível, produto por produto, com jitter de 3 a 7 s. 403/429 pausa só aquele mercado.</summary>
    public async Task<int> CollectOnlineAsync(IHttpClientFactory httpFactory, Func<TimeSpan, CancellationToken, Task> delay, CancellationToken ct)
    {
        var products = await db.Set<RadarProduct>().Where(product => product.IsActive).ToListAsync(ct);
        var markets = (await db.Set<RadarMarket>().Where(market => market.Kind == RadarMarketKind.Online && market.IsActive).ToListAsync(ct))
            .Where(market => market.IsAvailable(clock.UtcNow) && IsSafeTemplate(market.CollectUrlTemplate) && market.PricePath is not null)
            .ToList();
        var alerts = 0;

        foreach (var market in markets)
        {
            foreach (var product in products)
            {
                ct.ThrowIfCancellationRequested();

                try
                {
                    var url = market.CollectUrlTemplate!.Replace("{ean}", Uri.EscapeDataString(product.Ean)).Replace("{cep}", Uri.EscapeDataString(market.AnchorPostalCode ?? string.Empty));
                    using var client = httpFactory.CreateClient("radar");
                    using var response = await client.GetAsync(url, ct);

                    if (response.StatusCode is System.Net.HttpStatusCode.Forbidden or System.Net.HttpStatusCode.TooManyRequests)
                    {
                        market.RecordFailure($"Bloqueado pelo mercado (HTTP {(int)response.StatusCode}).", true, clock.UtcNow);
                        break;
                    }

                    response.EnsureSuccessStatusCode();
                    var price = ExtractPriceInCents(await response.Content.ReadAsStringAsync(ct), market.PricePath!);

                    market.RecordSuccess(clock.UtcNow);

                    if (price is not null && await RecordPriceAsync(product, market, price.Value, "online", ct))
                    {
                        alerts++;
                    }
                }
                catch (Exception exception) when (exception is HttpRequestException or TaskCanceledException && !ct.IsCancellationRequested)
                {
                    market.RecordFailure(exception.Message, false, clock.UtcNow);

                    if (!market.IsAvailable(clock.UtcNow))
                    {
                        break;
                    }
                }

                await db.SaveChangesAsync(ct);
                await delay(TimeSpan.FromMilliseconds(Random.Shared.Next(3000, 7001)), ct);
            }

            await db.SaveChangesAsync(ct);
        }

        return alerts;
    }
}
