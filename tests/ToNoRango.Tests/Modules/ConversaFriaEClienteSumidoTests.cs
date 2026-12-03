using ToNoRango.Domain.Marketing;
using ToNoRango.Domain.Messaging;
using Xunit;

namespace ToNoRango.Tests.Modules;

public sealed class ConversaFriaEClienteSumidoTests
{
    private static readonly DateTimeOffset T0 = new(2026, 12, 3, 15, 0, 0, TimeSpan.Zero);

    private static Conversation MidSale()
    {
        var conversation = new Conversation(Guid.NewGuid(), Guid.NewGuid(), "5511900000001", "Maria", T0);
        conversation.SetSalesState("{}");
        return conversation;
    }

    [Fact]
    public void ASaleLeftInTheChatIsRemindedOnlyInsideTheWindow()
    {
        var conversation = MidSale();

        Assert.False(conversation.NeedsRecoveryReminder(T0.AddMinutes(10)));
        Assert.True(conversation.NeedsRecoveryReminder(T0.AddMinutes(30)));
        Assert.False(conversation.NeedsRecoveryReminder(T0.AddHours(3)));
    }

    [Fact]
    public void NobodyIsRemindedTwiceInADayOrWhileAPersonIsAnswering()
    {
        var conversation = MidSale();
        conversation.MarkRecoveryReminder(T0.AddMinutes(30));
        conversation.Touch("oi", T0.AddHours(1));

        Assert.False(conversation.NeedsRecoveryReminder(T0.AddHours(2)));

        var handedOver = MidSale();
        handedOver.PauseBot(T0.AddHours(2));
        Assert.False(handedOver.NeedsRecoveryReminder(T0.AddMinutes(30)));
    }

    [Fact]
    public void OnlyCustomersWhoStoppedOrderingAreInvited()
    {
        var now = T0;
        var optedOut = new WinBackContact(Guid.NewGuid(), Guid.NewGuid(), "1100000004", now.AddDays(-200));
        optedOut.OptOut(now.AddDays(-199));
        PastOrder[] orders =
        [
            new("11900000001", "Sumiu", now.AddDays(-40)),
            new("11900000002", "Voltou", now.AddDays(-40)),
            new("11900000002", "Voltou", now.AddDays(-2)),
            new("11900000003", "Antigo demais", now.AddDays(-300)),
            new("11900000004", "Pediu para sair", now.AddDays(-40)),
        ];

        var targets = WinBackRules.Select(orders, [optedOut], 30, now);

        Assert.Equal("Sumiu", Assert.Single(targets).CustomerName);
    }

    [Theory]
    [InlineData("SAIR", true)]
    [InlineData(" parar. ", true)]
    [InlineData("quero parar de esperar", false)]
    public void OptOutNeedsTheExactWord(string text, bool expected) => Assert.Equal(expected, WinBackRules.IsOptOut(text));

    [Fact]
    public void TurningItOnNeedsACoupon()
    {
        var settings = new WinBackSettings(Guid.NewGuid(), Guid.NewGuid());

        Assert.Throws<ArgumentException>(() => settings.Update(true, null, 30));
        Assert.False(settings.IsEnabled);
    }

    [Fact]
    public void TheInvitationShowsTheDiscountInReaisAndHowToLeave()
    {
        var coupon = new Coupon(Guid.NewGuid(), Guid.NewGuid(), "VOLTA5", CouponKind.Fixed, 550, T0);

        var text = WinBackRules.Invitation("Maria Silva", "Loja", coupon, "https://exemplo/menu");

        Assert.Contains("Oi, Maria!", text);
        Assert.Contains("R$ 5,50 de desconto", text);
        Assert.Contains("responda SAIR", text);
    }
}
