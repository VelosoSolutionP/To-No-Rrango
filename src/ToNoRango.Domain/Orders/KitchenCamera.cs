using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Primitives;

namespace ToNoRango.Domain.Orders;

/// <summary>
/// Optional live view of the kitchen for the customer. Off until the store turns it on, and it only works with a
/// video device the store can connect. Nothing is recorded.
/// </summary>
public sealed class KitchenCameraSettings : AggregateRoot
{
    public Guid TenantId { get; private set; }
    public Guid EstablishmentId { get; private set; }
    public bool IsEnabled { get; private set; }
    /// <summary>When the store declared that its team knows the camera exists (LGPD).</summary>
    public DateTimeOffset? TeamInformedAt { get; private set; }

    private KitchenCameraSettings() { }

    public KitchenCameraSettings(Guid tenantId, Guid establishmentId)
    {
        Id = GuidV7.New();
        TenantId = Ensure.NotEmpty(tenantId, nameof(TenantId));
        EstablishmentId = Ensure.NotEmpty(establishmentId, nameof(EstablishmentId));
    }

    public void Enable(bool teamInformed, DateTimeOffset now)
    {
        if (!teamInformed && TeamInformedAt is null)
        {
            throw new ArgumentException("Confirme que a equipe da cozinha foi avisada sobre a câmera.", nameof(teamInformed));
        }

        TeamInformedAt ??= now;
        IsEnabled = true;
    }

    public void Disable() => IsEnabled = false;
}

public static class KitchenCameraRules
{
    public const int MaxFrameBytes = 200 * 1024;

    /// <summary>An image older than this is not "live" anymore.</summary>
    public static readonly TimeSpan FrameLifetime = TimeSpan.FromSeconds(15);

    /// <summary>The customer only looks into the kitchen while their own order is being made.</summary>
    public static bool CanWatch(OrderStatus status) => status == OrderStatus.Preparing;

    public static bool IsJpeg(ReadOnlySpan<byte> data) =>
        data.Length > 3 && data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF;
}
