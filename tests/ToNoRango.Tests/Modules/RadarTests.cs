using ToNoRango.Domain.Radar;
using ToNoRango.Infrastructure.Radar;

namespace ToNoRango.Tests.Modules;

public class RadarTests
{
    private static readonly DateTimeOffset Now = new(2026, 11, 21, 12, 0, 0, TimeSpan.Zero);

    private static string KeyWithCheckDigit(string first43)
    {
        // Módulo 11 da NFC-e, pesos 2..9 da direita para a esquerda.
        var sum = 0;
        var weight = 2;

        foreach (var digit in first43.Reverse())
        {
            sum += (digit - '0') * weight;
            weight = weight == 9 ? 2 : weight + 1;
        }

        var rest = sum % 11;
        return first43 + (rest < 2 ? 0 : 11 - rest);
    }

    [Fact]
    public void Chave_de_Minas_com_digito_certo_vale()
    {
        var key = KeyWithCheckDigit("3126115470000100015565001000000012100000001");

        Assert.True(RadarService.IsValidMinasKey(key));
        Assert.False(RadarService.IsValidMinasKey(key[..43] + (key[43] == '0' ? '1' : '0')));
        Assert.False(RadarService.IsValidMinasKey("35" + key[2..]));
        Assert.False(RadarService.IsValidMinasKey("123"));
    }

    [Theory]
    [InlineData("{\"data\":{\"price\":12.9}}", "data.price", 1290)]
    [InlineData("{\"data\":{\"price\":\"R$ 1.012,90\"}}", "data.price", 101290)]
    [InlineData("{\"items\":[{\"p\":4.99}]}", "items.0.p", 499)]
    [InlineData("{\"data\":{\"price\":0}}", "data.price", null)]
    [InlineData("{\"data\":{}}", "data.price", null)]
    [InlineData("não é json", "data.price", null)]
    public void Preco_e_lido_do_json(string json, string path, int? expected) =>
        Assert.Equal(expected, RadarService.ExtractPriceInCents(json, path) is { } cents ? (int)cents : null);

    [Theory]
    [InlineData("(31) 99999-8888", "5531999998888")]
    [InlineData("+55 31 98888-7777", "5531988887777")]
    [InlineData("3133334444", "553133334444")]
    [InlineData("123", null)]
    [InlineData(null, null)]
    public void Telefone_e_normalizado(string? raw, string? expected) => Assert.Equal(expected, RadarService.NormalizePhone(raw));

    [Theory]
    [InlineData("https://loja.com/api?ean={ean}&cep={cep}", true)]
    [InlineData("http://loja.com/api?ean={ean}", false)]
    [InlineData("https://loja.com/api", false)]
    [InlineData("https://127.0.0.1/api?ean={ean}", false)]
    [InlineData("https://localhost/api?ean={ean}", false)]
    [InlineData("https://10.0.0.5/api?ean={ean}", false)]
    public void Url_de_coleta_so_aceita_https_publico_com_ean(string url, bool expected) => Assert.Equal(expected, RadarService.IsSafeTemplate(url));

    [Fact]
    public void Bloqueio_403_429_pausa_so_aquele_mercado()
    {
        var blocked = new RadarMarket("A", "Betim", RadarMarketKind.Online, "https://a.com?ean={ean}", "p", null, null);
        var healthy = new RadarMarket("B", "Betim", RadarMarketKind.Online, "https://b.com?ean={ean}", "p", null, null);

        blocked.RecordFailure("HTTP 429", true, Now);

        Assert.False(blocked.IsAvailable(Now.AddMinutes(30)));
        Assert.True(blocked.IsAvailable(Now.AddHours(2)));
        Assert.True(healthy.IsAvailable(Now));
    }

    [Fact]
    public void Tres_falhas_seguidas_pausam_e_sucesso_zera()
    {
        var market = new RadarMarket("A", "Betim", RadarMarketKind.Online, "https://a.com?ean={ean}", "p", null, null);

        market.RecordFailure("x", false, Now);
        market.RecordFailure("x", false, Now);
        Assert.True(market.IsAvailable(Now));

        market.RecordFailure("x", false, Now);
        Assert.False(market.IsAvailable(Now));

        market.Resume();
        market.RecordFailure("x", false, Now);
        market.RecordSuccess(Now);
        Assert.Equal(0, market.ConsecutiveFailures);
    }

    [Fact]
    public void Mensagem_usa_o_texto_combinado_e_a_economia_do_fardo()
    {
        var product = new RadarProduct("Skol 350ml", "7891991010023", 499, 12, Now);
        var market = new RadarMarket("Atacarejo X", "Contagem", RadarMarketKind.Online, "https://a.com?ean={ean}", "p", null, null);
        var alert = new RadarAlert(product, market.Id, 449, Now);

        var text = RadarService.BuildMessage(product, market, alert);

        Assert.Equal(600, alert.SavingPerPackInCents);
        Assert.Contains("*Skol 350ml*", text);
        Assert.Contains("Atacarejo X (Contagem)", text);
        Assert.Contains("R$ 4,49", text);
        Assert.Contains("R$ 4,99", text);
        Assert.Contains("R$ 6,00 por fardo", text);
    }

    [Fact]
    public void Envio_falho_tenta_ate_tres_vezes()
    {
        var dispatch = new RadarDispatch(Guid.NewGuid(), Guid.NewGuid(), "5531999998888", "oi", Now);

        dispatch.MarkFailed("x");
        dispatch.MarkFailed("x");
        Assert.Equal(RadarDispatchStatus.Pending, dispatch.Status);

        dispatch.MarkFailed("x");
        Assert.Equal(RadarDispatchStatus.Failed, dispatch.Status);
    }
}
