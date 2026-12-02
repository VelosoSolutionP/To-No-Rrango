using ToNoRango.Domain.Orders;

namespace ToNoRango.Tests.Modules;

public class RecuperacaoDeVendaTests
{
    private static readonly DateTimeOffset T0 = new(2026, 12, 2, 12, 0, 0, TimeSpan.Zero);

    private static Order Make(PaymentMethod method = PaymentMethod.Pix, OrderChannel channel = OrderChannel.Web) =>
        Order.Create(Guid.NewGuid(), Guid.NewGuid(), "TR-1", "Maria Silva", "31999990000", FulfillmentType.Pickup, method,
            null, null, null, null, null, null, null, null, null, 0, "cliente", T0, channel);

    [Fact]
    public void Pix_nao_pago_so_e_lembrado_depois_de_15_minutos_e_antes_de_3_horas()
    {
        var order = Make();

        Assert.False(order.NeedsRecoveryReminder(T0.AddMinutes(5)));
        Assert.True(order.NeedsRecoveryReminder(T0.AddMinutes(16)));
        Assert.False(order.NeedsRecoveryReminder(T0.AddHours(4)));
    }

    [Fact]
    public void Cada_pedido_e_lembrado_uma_vez()
    {
        var order = Make();
        order.MarkRecoveryReminder(T0.AddMinutes(16));

        Assert.False(order.NeedsRecoveryReminder(T0.AddMinutes(30)));
    }

    [Theory]
    [InlineData(PaymentMethod.Cash)]
    [InlineData(PaymentMethod.CardOnDelivery)]
    public void Pagamento_na_entrega_nao_e_venda_perdida(PaymentMethod method) =>
        Assert.False(Make(method).NeedsRecoveryReminder(T0.AddMinutes(30)));

    [Theory]
    [InlineData(OrderChannel.Pdv)]
    [InlineData(OrderChannel.Waiter)]
    [InlineData(OrderChannel.Table)]
    public void Pedido_do_balcao_ou_da_mesa_nao_recebe_lembrete(OrderChannel channel) =>
        Assert.False(Make(PaymentMethod.Pix, channel).NeedsRecoveryReminder(T0.AddMinutes(30)));
}
