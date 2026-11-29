using ToNoRango.Application.Zest;

namespace ToNoRango.Tests.Modules;

public class ZestBrainTests
{
    private static ZestContext Context(ZestOrder? order = null, IReadOnlyList<ZestZone>? zones = null) => new(
        "Açaí do Teste",
        "https://x/menu/teste",
        "Rua A, 1",
        true,
        true,
        500,
        0,
        "Pix e dinheiro",
        zones ?? [],
        [new ZestMenuItem("X Burger", 2000, "Lanches", true, null), new ZestMenuItem("Açaí 500ml", 1800, "Açaí", false, null)],
        [new ZestKnowledge("Horário", "Abrimos às 18h.", "horario, abre")],
        order);

    [Theory]
    [InlineData("quero falar com um atendente", ZestIntent.Handoff)]
    [InlineData("cadê meu pedido?", ZestIntent.OrderStatus)]
    [InlineData("que horas abre?", ZestIntent.Knowledge)]
    [InlineData("quanto custa o X-Burger?", ZestIntent.ItemPrice)]
    [InlineData("qual a taxa de entrega", ZestIntent.Delivery)]
    [InlineData("me manda o cardápio", ZestIntent.Menu)]
    [InlineData("onde fica a loja?", ZestIntent.Address)]
    [InlineData("aceita pix?", ZestIntent.Payment)]
    [InlineData("boa noite", ZestIntent.Greeting)]
    [InlineData("Oii", ZestIntent.Greeting)]
    [InlineData("ooi", ZestIntent.Greeting)]
    [InlineData("oieee", ZestIntent.Greeting)]
    [InlineData("opa tudo bem", ZestIntent.Greeting)]
    [InlineData("qual o sentido da vida", ZestIntent.Unknown)]
    public void Intencao_EReconhecida(string message, ZestIntent intent) =>
        Assert.Equal(intent, ZestBrain.Answer(Context(), message).Intent);

    [Theory]
    [InlineData("cadê meu pedido?")]
    [InlineData("já saiu?")]
    [InlineData("já paguei")]
    [InlineData("quero acompanhar")]
    [InlineData("manda o comprovante")]
    public void Acompanhamento_EPerguntaDePedidoJaFeito(string message) =>
        Assert.True(ZestBrain.IsOrderQuery(message));

    [Theory]
    [InlineData("quero pedir")]
    [InlineData("quanto custa o x burger")]
    [InlineData("qual o horário")]
    public void PerguntaComum_NaoEAcompanhamento(string message) =>
        Assert.False(ZestBrain.IsOrderQuery(message));

    [Fact]
    public void Acompanhamento_MostraStatusPagamentoELink()
    {
        var order = new ZestOrder("TR-123", "em preparo", "https://x/p/TR-123", "Pagamento ainda pendente. Pague com Pix ou cartão nesta página: https://x/p/TR-123");

        var text = ZestBrain.Answer(Context(order), "cadê meu pedido?").Text;

        Assert.Contains("TR-123", text);
        Assert.Contains("em preparo", text);
        Assert.Contains("Pagamento ainda pendente", text);
        Assert.Contains("https://x/p/TR-123", text);
    }

    [Fact]
    public void Acompanhamento_SemPedido_NaoInventa()
    {
        var reply = ZestBrain.Answer(Context(), "já paguei");

        Assert.Equal(ZestIntent.OrderStatus, reply.Intent);
        Assert.Contains("Não encontrei pedidos recentes", reply.Text);
    }

    [Fact]
    public void Preco_UsaValorDoCardapio() =>
        Assert.Contains("R$ 20,00", ZestBrain.Answer(Context(), "quanto custa o x burger").Text);

    [Fact]
    public void ItemIndisponivel_NaoInformaComoDisponivel() =>
        Assert.Contains("indisponível", ZestBrain.Answer(Context(), "tem açaí 500ml?").Text);

    [Fact]
    public void Status_SoRespondeComPedidoDoTelefone()
    {
        Assert.DoesNotContain("TR-1", ZestBrain.Answer(Context(), "meu pedido").Text);
        Assert.Contains("TR-1", ZestBrain.Answer(Context(new ZestOrder("TR-1", "em preparo", "https://x")), "meu pedido").Text);
    }

    [Fact]
    public void Entrega_UsaTaxaDoBairroQuandoExisteRegiao() =>
        Assert.Contains("R$ 7,00", ZestBrain.Answer(Context(zones: [new ZestZone("Vila Nova", 700)]), "taxa de entrega na vila nova").Text);

    [Fact]
    public void PalavraParcial_NaoDisparaIntencao() =>
        Assert.NotEqual(ZestIntent.Greeting, ZestBrain.Answer(Context(), "noite passada").Intent);
}
