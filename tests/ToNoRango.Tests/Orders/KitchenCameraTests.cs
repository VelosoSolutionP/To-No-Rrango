using ToNoRango.Application.Orders;
using ToNoRango.Domain.Orders;

namespace ToNoRango.Tests.Orders;

public sealed class KitchenCameraTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 3, 15, 0, 0, TimeSpan.Zero);

    [Fact]
    public void Camera_starts_off_and_needs_the_team_to_be_informed()
    {
        var settings = new KitchenCameraSettings(Guid.NewGuid(), Guid.NewGuid());

        Assert.False(settings.IsEnabled);
        Assert.Throws<ArgumentException>(() => settings.Enable(teamInformed: false, Now));

        settings.Enable(teamInformed: true, Now);
        settings.Disable();
        settings.Enable(teamInformed: false, Now.AddDays(1));

        Assert.True(settings.IsEnabled);
        Assert.Equal(Now, settings.TeamInformedAt);
    }

    [Theory]
    [InlineData(OrderStatus.Pending, false)]
    [InlineData(OrderStatus.Confirmed, false)]
    [InlineData(OrderStatus.Preparing, true)]
    [InlineData(OrderStatus.Ready, false)]
    [InlineData(OrderStatus.Delivered, false)]
    [InlineData(OrderStatus.Cancelled, false)]
    public void Customer_only_watches_while_the_order_is_being_made(OrderStatus status, bool expected) =>
        Assert.Equal(expected, KitchenCameraRules.CanWatch(status));

    [Fact]
    public void An_old_image_is_not_shown_as_live()
    {
        var frames = new KitchenFrames();
        var store = Guid.NewGuid();
        frames.Put(store, [0xFF, 0xD8, 0xFF, 0x00], Now);

        Assert.NotNull(frames.Get(store, Now.AddSeconds(10)));
        Assert.Null(frames.Get(Guid.NewGuid(), Now));
        Assert.Null(frames.Get(store, Now.AddSeconds(16)));
    }

    [Fact]
    public void Only_jpeg_images_are_accepted()
    {
        Assert.True(KitchenCameraRules.IsJpeg(new byte[] { 0xFF, 0xD8, 0xFF, 0xE0 }));
        Assert.False(KitchenCameraRules.IsJpeg("<svg></svg>"u8));
    }
}
