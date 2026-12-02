using ToNoRango.Domain.Marketing;

namespace ToNoRango.Tests.Modules;

public class CouponTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 2, 12, 0, 0, TimeSpan.Zero);

    private static Coupon Make(CouponKind kind = CouponKind.Percent, long value = 10) =>
        new(Guid.NewGuid(), Guid.NewGuid(), "bem-vindo 10", kind, value, Now);

    [Fact]
    public void Codigo_e_normalizado_em_maiusculas_sem_simbolos() => Assert.Equal("BEMVINDO10", Make().Code);

    [Theory]
    [InlineData(CouponKind.Percent, 10, 5000, 500)]
    [InlineData(CouponKind.Percent, 100, 5000, 5000)]
    [InlineData(CouponKind.Fixed, 700, 5000, 700)]
    [InlineData(CouponKind.Fixed, 9000, 5000, 5000)]
    public void Desconto_nunca_passa_do_valor_dos_produtos(CouponKind kind, long value, long subtotal, long expected) =>
        Assert.Equal(expected, Make(kind, value).DiscountFor(subtotal));

    [Theory]
    [InlineData(CouponKind.Percent, 0)]
    [InlineData(CouponKind.Percent, 101)]
    [InlineData(CouponKind.Fixed, 0)]
    public void Valor_invalido_e_recusado(CouponKind kind, long value) =>
        Assert.Throws<ArgumentException>(() => Make(kind, value));

    [Fact]
    public void Codigo_curto_e_recusado() =>
        Assert.Throws<ArgumentException>(() => new Coupon(Guid.NewGuid(), Guid.NewGuid(), "ab", CouponKind.Percent, 10, Now));

    [Fact]
    public void Respeita_validade_limite_e_pedido_minimo()
    {
        var coupon = Make();
        coupon.Update("PROMO", null, CouponKind.Percent, 10, 3000, 1, Now.AddDays(1));

        Assert.Contains("a partir de", coupon.CheckUsable(2000, Now));
        Assert.Null(coupon.CheckUsable(3000, Now));
        Assert.Contains("venceu", coupon.CheckUsable(3000, Now.AddDays(2)));

        coupon.Redeem();
        Assert.Contains("limite", coupon.CheckUsable(3000, Now));

        coupon.SetActive(false);
        Assert.Contains("ativo", coupon.CheckUsable(3000, Now));
    }
}
