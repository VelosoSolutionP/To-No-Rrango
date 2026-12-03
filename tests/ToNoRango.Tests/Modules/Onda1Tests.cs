using ToNoRango.Application.Zest;
using ToNoRango.Domain.Marketing;
using ToNoRango.Domain.Orders;
using Xunit;

namespace ToNoRango.Tests.Modules;

public sealed class Onda1Tests
{
    private static readonly DateTimeOffset T0 = new(2026, 12, 3, 15, 0, 0, TimeSpan.Zero);

    private static CashbackAccount Account(long balance)
    {
        var account = new CashbackAccount(Guid.NewGuid(), Guid.NewGuid(), "1100000001", T0);
        account.Earn(balance, 90, T0);
        return account;
    }

    [Fact]
    public void CashbackIsEarnedOnProductsAndNeverPaysTheWholeOrder()
    {
        Assert.Equal(150, CashbackRules.Earned(6000, 1000, 3));
        Assert.Equal(900, CashbackRules.Usable(5000, 1000, 0));
        Assert.Equal(0, CashbackRules.Usable(5000, 1000, 950));
    }

    [Fact]
    public void BalanceExpiresAndCannotBeSpentTwice()
    {
        var account = Account(500);

        Assert.Equal(0, account.Available(T0.AddDays(91)));
        account.Spend(500, T0);
        Assert.Throws<InvalidOperationException>(() => account.Spend(1, T0));
        account.GiveBack(500, T0.AddDays(100));
        Assert.Equal(500, account.Available(T0.AddDays(120)));
    }

    [Fact]
    public void SpendingOnTheMenuNeedsTheRightCodeAndGuessingRunsOut()
    {
        var account = Account(500);
        account.IssueCode("certo", T0);

        for (var attempt = 0; attempt < CashbackAccount.MaxCodeAttempts; attempt++)
        {
            Assert.False(account.TryRedeemCode("errado", "passe", T0));
        }

        Assert.False(account.TryRedeemCode("certo", "passe", T0));

        account.IssueCode("novo", T0.AddMinutes(2));
        Assert.True(account.TryRedeemCode("novo", "passe", T0.AddMinutes(3)));
        Assert.True(account.Accepts("passe", T0.AddMinutes(10)));
        Assert.False(account.Accepts("passe", T0.AddHours(1)));
        account.Spend(100, T0.AddMinutes(10));
        Assert.False(account.Accepts("passe", T0.AddMinutes(11)));
    }

    [Fact]
    public void FreeDeliveryCouponGivesNoProductDiscount()
    {
        var coupon = new Coupon(Guid.NewGuid(), Guid.NewGuid(), "FRETE", CouponKind.FreeDelivery, 999, T0);

        Assert.Equal(0, coupon.Value);
        Assert.Equal(0, coupon.DiscountFor(5000));
    }

    [Fact]
    public void EstimateComesFromRealTimesOnlyWithEnoughOfThem()
    {
        Assert.Null(DeliveryEstimator.FromDurations([30, 32, 35, 40]));

        var estimate = DeliveryEstimator.FromDurations([1, 28, 31, 33, 36, 52, 900])!;

        Assert.Equal(35, estimate.MinMinutes);
        Assert.Equal(55, estimate.MaxMinutes);
    }

    [Fact]
    public void TheGrillCooksInStepsLikeTheKitchen()
    {
        Assert.True(OrderItem.IsStepOf(PrepStation.Grill, ItemPrepStatus.Queued));
        Assert.False(OrderItem.IsStepOf(PrepStation.Bar, ItemPrepStatus.Queued));
    }

    [Theory]
    [InlineData("repetir", true)]
    [InlineData("manda o mesmo de sempre", true)]
    [InlineData("quero pedir de novo", true)]
    [InlineData("quero um acai", false)]
    public void TheUsualIsUnderstood(string message, bool expected) => Assert.Equal(expected, ZestSalesFlow.WantsRepeat(message));

    [Fact]
    public void RepeatingUsesTodaysPriceAndLeavesOutWhatLeftTheMenu()
    {
        var acai = Guid.NewGuid();
        var option = new SalesOption(Guid.NewGuid(), "700ml", 600, true);
        var catalog = new SalesCatalog(
            "https://menu",
            [new SalesCategory("Açaí", [new SalesItem(acai, "Açaí", null, 2000, true, [new SalesGroup("Tamanho", 1, 1, [option])])])],
            true, true, 0, null, null, null);
        var state = new SalesState();

        var turn = ZestSalesFlow.Repeat(state, [new PastLine(acai, "Açaí", 2, [("Tamanho", "700ml")]), new PastLine(Guid.NewGuid(), "Sumiu", 1, [])], catalog)!;

        Assert.Equal(SalesStep.CartReview, turn.State.Step);
        Assert.Equal(5200, state.SubtotalInCents);
        Assert.Contains("Sumiu", turn.Reply);
    }
}
