using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Security.Cryptography.Xml;
using System.Xml;
using Microsoft.Extensions.Logging.Abstractions;
using ToNoRango.Application.Fiscal;
using ToNoRango.Domain.Catalog;
using ToNoRango.Domain.Fiscal;
using ToNoRango.Domain.Orders;
using ToNoRango.Infrastructure.Fiscal;

namespace ToNoRango.Tests.Modules;

/// <summary>
/// Builds real NF-e and NFC-e with a throwaway certificate, signs them and checks them against the
/// official SEFAZ schemas. Nothing is sent: transmission needs a real certificate and homologation.
/// </summary>
public class DfeEmitterTests
{
    private const string Cnpj = "11222333000181";
    private static readonly Guid TenantId = Guid.NewGuid();
    private static readonly Guid EstablishmentId = Guid.NewGuid();
    private static readonly DateTimeOffset Now = new(2026, 11, 10, 15, 0, 0, TimeSpan.FromHours(-3));

    private static (byte[] Pfx, string Password) TestCertificate()
    {
        using var rsa = RSA.Create(2048);
        var request = new CertificateRequest($"CN=LOJA TESTE LTDA:{Cnpj}, O=ICP-Brasil, C=BR", rsa, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        using var certificate = request.CreateSelfSigned(Now.AddDays(-1), Now.AddYears(1));
        return (certificate.Export(X509ContentType.Pfx, "senha-teste"), "senha-teste");
    }

    private static FiscalProfile Profile()
    {
        var profile = new FiscalProfile(TenantId, EstablishmentId);
        profile.Update("LOJA TESTE LTDA", "To-No-Rango Teste", Cnpj, "0623079040081", "Rua das Flores", "100", "Centro", "Contagem", "MG", "32000000", "3118601", 1, 10);
        profile.SetRegime(TaxRegime.LucroPresumido);
        return profile;
    }

    private static (Order Order, Dictionary<Guid, ProductFiscalData> Taxes) PaidOrder(FulfillmentType fulfillment = FulfillmentType.Pickup)
    {
        var order = Order.Create(TenantId, EstablishmentId, "TR-20261110-ABCDEF12", "Ana Cliente", "31999998888", fulfillment, PaymentMethod.Cash,
            fulfillment == FulfillmentType.Delivery ? "Rua A" : null, fulfillment == FulfillmentType.Delivery ? "10" : null, null,
            fulfillment == FulfillmentType.Delivery ? "Centro" : null, fulfillment == FulfillmentType.Delivery ? "Contagem" : null,
            fulfillment == FulfillmentType.Delivery ? "MG" : null, fulfillment == FulfillmentType.Delivery ? "32000000" : null,
            null, null, fulfillment == FulfillmentType.Delivery ? 700 : 0, "teste", Now);
        var burger = new MenuItem(TenantId, EstablishmentId, Guid.NewGuid(), "X Burger", null, null, 2590, true, 0, Now);
        var soda = new MenuItem(TenantId, EstablishmentId, Guid.NewGuid(), "Refrigerante lata", null, null, 650, true, 0, Now);
        order.AddItem(burger, 2, null, null);
        order.AddItem(soda, 1, null, null, PrepStation.Bar);
        order.ApplyDiscount(300, "cupom", Now);

        var food = new ProductFiscalData(TenantId, EstablishmentId, burger.Id);
        food.Update("21069090", "5102", null, "00", 18m, "01", 0.65m, 3m);
        var drink = new ProductFiscalData(TenantId, EstablishmentId, soda.Id);
        drink.Update("22021000", "5405", "0300700", "60", 0m, "04", 0m, 0m);

        return (order, new Dictionary<Guid, ProductFiscalData> { [burger.Id] = food, [soda.Id] = drink });
    }

    private static DfeIssue Issue(int model, NfeRecipientRequest? recipient = null, FulfillmentType fulfillment = FulfillmentType.Pickup)
    {
        var (pfx, password) = TestCertificate();
        var profile = Profile();
        var (order, taxes) = PaidOrder(fulfillment);
        var document = new FiscalDocument(TenantId, EstablishmentId, order.Id, order.Code, 1, 10, 2, order.TotalInCents, Now, model, recipient?.Document, recipient?.Name);
        return DfeService.BuildIssue(profile, document, order, taxes, recipient, Now, new DfeCredentials(pfx, password, "1", "0123456789ABCDEF0123456789ABCDEF"));
    }

    private static DfeIssue SimplesIssue(TaxRegime regime, int model, string code, NfeRecipientRequest? recipient = null)
    {
        var issue = Issue(model, recipient);
        return issue with
        {
            Issuer = issue.Issuer with { Regime = regime },
            Lines = issue.Lines.Select(line => line with { IcmsCst = code, IcmsRate = 0, Cfop = "5102", Cest = null }).ToList(),
        };
    }

    [Theory]
    [InlineData(TaxRegime.SimplesNacional, 65, "102", "1")]
    [InlineData(TaxRegime.SimplesNacional, 65, "500", "1")]
    [InlineData(TaxRegime.SimplesNacional, 65, "400", "1")]
    [InlineData(TaxRegime.Mei, 65, "102", "4")]
    [InlineData(TaxRegime.Mei, 65, "300", "4")]
    public void SimplesEMei_NfceValidaNoEsquemaOficial(TaxRegime regime, int model, string code, string crt)
    {
        var result = Emitter().Sign(SimplesIssue(regime, model, code));

        Assert.Contains($"<CRT>{crt}</CRT>", result.Xml);
        Assert.Contains($"<CSOSN>{code}</CSOSN>", result.Xml);
        Assert.Contains("<PISOutr><CST>49</CST>", result.Xml);
        Assert.Contains("<vICMS>0.00</vICMS>", result.Xml);
        Assert.Contains("<vPIS>0.00</vPIS>", result.Xml);
        AssertSignatureValid(result.Xml!);
    }

    [Fact]
    public void Simples_NfeValidaNoEsquemaOficial()
    {
        var recipient = new NfeRecipientRequest("52998224725", "Ana Cliente", null, "Rua A", "10", "Centro", "3118601", "Contagem", "MG", "32000000", null);
        var result = Emitter().Sign(SimplesIssue(TaxRegime.SimplesNacional, 55, "102", recipient));

        Assert.Contains("<CRT>1</CRT>", result.Xml);
        AssertSignatureValid(result.Xml!);
    }

    [Theory]
    [InlineData(TaxRegime.LucroPresumido, 65, "102", "5102", false)]
    [InlineData(TaxRegime.LucroPresumido, 65, "00", "5102", true)]
    [InlineData(TaxRegime.SimplesNacional, 65, "00", "5102", false)]
    [InlineData(TaxRegime.SimplesNacional, 65, "500", "5405", true)]
    [InlineData(TaxRegime.Mei, 65, "500", "5405", false)]
    [InlineData(TaxRegime.Mei, 65, "102", "5405", false)]
    [InlineData(TaxRegime.Mei, 65, "400", "5102", false)]
    [InlineData(TaxRegime.Mei, 55, "400", "6102", true)]
    public void CodigosPorRegime(TaxRegime regime, int model, string code, string cfop, bool accepted) =>
        Assert.Equal(accepted, FiscalRegimes.Check(regime, model, code, cfop) is null);

    [Theory]
    [InlineData(65)]
    [InlineData(55)]
    public void RegimeNormal_DestacaIbsECbsEm2026(int model)
    {
        var recipient = model == 55 ? new NfeRecipientRequest("52998224725", "Ana Cliente", null, "Rua A", "10", "Centro", "3118601", "Contagem", "MG", "32000000", null) : null;
        var result = Emitter().Sign(Issue(model, recipient));

        var document = new XmlDocument();
        document.LoadXml(result.Xml!);
        var items = document.GetElementsByTagName("det").Cast<XmlElement>().Select(item => (XmlElement)item.GetElementsByTagName("IBSCBS")[0]!).ToList();
        decimal Value(XmlElement parent, string tag) => decimal.Parse(parent.GetElementsByTagName(tag)[0]!.InnerText, System.Globalization.CultureInfo.InvariantCulture);

        Assert.Equal(2, items.Count);
        Assert.All(items, item =>
        {
            var taxBase = Value(item, "vBC");
            var line = (XmlElement)item.ParentNode!.ParentNode!;
            var others = new[] { "vICMS", "vPIS", "vCOFINS" }.Where(tag => line.GetElementsByTagName(tag).Count > 0).Sum(tag => Value(line, tag));
            var discount = line.GetElementsByTagName("vDesc").Count > 0 ? Value(line, "vDesc") : 0;

            Assert.Equal(Value(line, "vProd") - discount - others, taxBase);
            Assert.Equal(Math.Round(taxBase * 0.009m, 2, MidpointRounding.AwayFromZero), Value(item, "vCBS"));
            Assert.Equal(Math.Round(taxBase * 0.001m, 2, MidpointRounding.AwayFromZero), Value(item, "vIBSUF"));
        });

        var total = (XmlElement)document.GetElementsByTagName("IBSCBSTot")[0]!;
        Assert.Equal(items.Sum(item => Value(item, "vBC")), Value(total, "vBCIBSCBS"));
        Assert.Equal(items.Sum(item => Value(item, "vCBS")), Value(total, "vCBS"));
        AssertSignatureValid(result.Xml!);
    }

    [Theory]
    [InlineData(TaxRegime.SimplesNacional, 2026)]
    [InlineData(TaxRegime.Mei, 2026)]
    [InlineData(TaxRegime.LucroReal, 2027)]
    public void IbsECbs_NaoVaoNoSimplesNemSemAliquotaDefinida(TaxRegime regime, int year) =>
        Assert.Null(FiscalRegimes.IbsCbs(regime, new DateTimeOffset(year, 6, 1, 12, 0, 0, TimeSpan.FromHours(-3))));

    [Fact]
    public void SefazForaDoAr_ContaComoSemResposta_MesmoEmbrulhada()
    {
        Assert.True(ZeusDfeEmitter.IsCommunication(new AggregateException(new HttpRequestException("sem rede"))));
        Assert.False(ZeusDfeEmitter.IsCommunication(new AggregateException(new InvalidOperationException("defeito"))));
    }

    private static ZeusDfeEmitter Emitter() => new(NullLogger<ZeusDfeEmitter>.Instance);

    private static void AssertSignatureValid(string xml)
    {
        var document = new XmlDocument { PreserveWhitespace = true };
        document.LoadXml(xml);
        var signature = (XmlElement)document.GetElementsByTagName("Signature", SignedXml.XmlDsigNamespaceUrl)[0]!;
        var signed = new SignedXml(document);
        signed.LoadXml(signature);
        Assert.True(signed.CheckSignature(), "A assinatura digital não confere.");
    }

    [Fact]
    public void Nfce_AssinadaEValidaNoEsquemaOficial()
    {
        var result = Emitter().Sign(Issue(65));

        Assert.Equal(DfeOutcome.SignedOffline, result.Outcome);
        Assert.Equal(44, result.AccessKey!.Length);
        Assert.Equal("65", result.AccessKey.Substring(20, 2));
        Assert.Equal(Cnpj, result.AccessKey.Substring(6, 14));
        Assert.Contains("<qrCode>", result.Xml);
        Assert.Contains("<vNF>55.30</vNF>", result.Xml); // 2 × 25,90 + 6,50 − 3,00
        Assert.Contains("NOTA FISCAL EMITIDA EM AMBIENTE DE HOMOLOGACAO", result.Xml);
        AssertSignatureValid(result.Xml!);
    }

    [Fact]
    public void Nfe_ComDestinatarioEFreteAssinadaEValida()
    {
        var recipient = new NfeRecipientRequest("52998224725", "Ana Cliente", null, "Rua A", "10", "Centro", "3118601", "Contagem", "MG", "32000000", "ana@exemplo.com");
        var result = Emitter().Sign(Issue(55, recipient, FulfillmentType.Delivery));

        Assert.Equal("55", result.AccessKey!.Substring(20, 2));
        Assert.Contains("<CPF>52998224725</CPF>", result.Xml);
        Assert.Contains("<vFrete>7.00</vFrete>", result.Xml);
        Assert.Contains("<vNF>62.30</vNF>", result.Xml);
        Assert.DoesNotContain("<qrCode>", result.Xml);
        AssertSignatureValid(result.Xml!);
    }

    [Fact]
    public void Devolucao_ReferenciaANotaDeOrigemEValidaNoEsquema()
    {
        var supplier = new NfeRecipientRequest("11444777000161", "FORNECEDOR LTDA", "0623079040081", "Rua B", "20", "Centro", "3550308", "Sao Paulo", "SP", "01001000", null);
        const string origin = "35261111444777000161550010000012341000012345";
        var issue = Issue(55, supplier) with
        {
            Purpose = 4,
            Nature = "DEVOLUCAO DE COMPRA PARA COMERCIALIZACAO",
            ReferencedKeys = [origin],
            FinalConsumer = false,
            Payments = [],
            Lines = [new DfeLine("A1", "Acai 10L", 2, 18000, 0, 0, "21069090", "6202", null, "00", 12m, "01", 1.65m, 7.6m, true)],
        };

        var result = Emitter().Sign(issue);

        Assert.Contains("<finNFe>4</finNFe>", result.Xml);
        Assert.Contains($"<refNFe>{origin}</refNFe>", result.Xml);
        Assert.Contains("<natOp>DEVOLUCAO DE COMPRA PARA COMERCIALIZACAO</natOp>", result.Xml);
        Assert.Contains("<indFinal>0</indFinal>", result.Xml);
        Assert.Contains("<idDest>2</idDest>", result.Xml);
        Assert.Contains("<CFOP>6202</CFOP>", result.Xml);
        AssertSignatureValid(result.Xml!);
    }

    [Fact]
    public void ContingenciaOffline_TemOutraChaveEJustificativa()
    {
        var issue = Issue(65);
        var normal = Emitter().Sign(issue);
        var offline = Emitter().Sign(issue with { OfflineContingency = true, ContingencyAt = Now, ContingencyReason = "SEFAZ SEM RESPOSTA NO MOMENTO DA VENDA" });

        Assert.Equal("9", offline.AccessKey!.Substring(34, 1));
        Assert.NotEqual(normal.AccessKey, offline.AccessKey);
        Assert.Contains("<tpEmis>9</tpEmis>", offline.Xml);
        Assert.Contains("<xJust>SEFAZ SEM RESPOSTA NO MOMENTO DA VENDA</xJust>", offline.Xml);
        AssertSignatureValid(offline.Xml!);
    }

    [Fact]
    public void Nfce_SemCscNaoEmite()
    {
        var issue = Issue(65);
        Assert.Throws<InvalidOperationException>(() => Emitter().Sign(issue with { Credentials = issue.Credentials with { CscId = null } }));
    }

    [Fact]
    public void Certificado_LeCnpjEValidade()
    {
        var (pfx, password) = TestCertificate();
        var read = Emitter().ReadCertificate(pfx, password);

        Assert.Equal(Cnpj, read.Cnpj);
        Assert.True(read.ExpiresAt > Now);
        Assert.ThrowsAny<CryptographicException>(() => Emitter().ReadCertificate(pfx, "errada"));
    }

    [Fact]
    public void Rateio_DeFreteEDescontoFechaNoCentavo()
    {
        var parts = DfeService.Spread(1000, [2590 * 2, 650]);
        Assert.Equal(1000, parts.Sum());
        Assert.All(parts, part => Assert.True(part >= 0));
    }

    [Fact]
    public void Inutilizacao_ExigeJustificativaEFaixaValida()
    {
        Assert.Throws<ArgumentException>(() => new FiscalNumberGap(TenantId, EstablishmentId, 65, 1, 5, 4, 2, "falha no sistema de vendas", Now));
        Assert.Throws<ArgumentException>(() => new FiscalNumberGap(TenantId, EstablishmentId, 65, 1, 5, 6, 2, "curta", Now));
        var gap = new FiscalNumberGap(TenantId, EstablishmentId, 65, 1, 5, 6, 2, "numeracao pulada por falha no sistema", Now);
        Assert.Equal(NumberGapStatus.Pending, gap.Status);
    }

    [Fact]
    public void Cancelamento_SoDeNotaAutorizada()
    {
        var document = new FiscalDocument(TenantId, EstablishmentId, Guid.NewGuid(), "X", 1, 1, 2, 100, Now);
        Assert.Throws<InvalidOperationException>(() => document.Cancel("135", "cliente desistiu da compra", null, Now));

        document.Authorize("1".PadLeft(44, '1'), "123", "<xml/>", "ok", Now);
        document.Cancel("135000000000001", "cliente desistiu da compra", "<evento/>", Now);
        Assert.Equal(FiscalDocumentStatus.Cancelled, document.Status);
    }
}
