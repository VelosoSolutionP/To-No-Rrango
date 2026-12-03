using System.Collections.Concurrent;
using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Common;
using ToNoRango.Domain.Orders;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Results;

namespace ToNoRango.Application.Orders;

public sealed record KitchenCameraRequest(bool IsEnabled, bool TeamInformed);

public sealed record KitchenCameraDto(bool IsEnabled, bool TeamInformed);

/// <summary>Holds only the newest image of each kitchen, in memory. Nothing goes to disk or database.</summary>
public sealed class KitchenFrames
{
    private readonly ConcurrentDictionary<Guid, (byte[] Data, DateTimeOffset At)> latest = new();

    public void Put(Guid establishmentId, byte[] data, DateTimeOffset now) => latest[establishmentId] = (data, now);

    public byte[]? Get(Guid establishmentId, DateTimeOffset now)
    {
        if (!latest.TryGetValue(establishmentId, out var frame))
        {
            return null;
        }

        if (now - frame.At > KitchenCameraRules.FrameLifetime)
        {
            latest.TryRemove(establishmentId, out _);
            return null;
        }

        return frame.Data;
    }

    public void Drop(Guid establishmentId) => latest.TryRemove(establishmentId, out _);
}

public sealed class KitchenCameraService(
    IRepository<KitchenCameraSettings> settings,
    IEstablishmentRepository establishments,
    IOrderRepository orders,
    KitchenFrames frames,
    IUnitOfWork unitOfWork,
    IClock clock)
{
    public async Task<Result<KitchenCameraDto>> GetAsync(Guid establishmentId, CancellationToken cancellationToken)
    {
        if (await establishments.GetByIdAsync(establishmentId, cancellationToken) is null)
        {
            return Result<KitchenCameraDto>.Failure(CommonErrors.EstablishmentNotFound);
        }

        return ToDto(await SettingsOfAsync(establishmentId, cancellationToken));
    }

    public Task<Result<KitchenCameraDto>> SaveAsync(Guid establishmentId, KitchenCameraRequest request, CancellationToken cancellationToken) =>
        Guarded.RunAsync<KitchenCameraDto>(async () =>
        {
            var establishment = await establishments.GetByIdAsync(establishmentId, cancellationToken);

            if (establishment is null)
            {
                return Result<KitchenCameraDto>.Failure(CommonErrors.EstablishmentNotFound);
            }

            var current = await SettingsOfAsync(establishmentId, cancellationToken);

            if (current is null)
            {
                current = new KitchenCameraSettings(establishment.TenantId, establishmentId);
                settings.Add(current);
            }

            if (request.IsEnabled)
            {
                current.Enable(request.TeamInformed, clock.UtcNow);
            }
            else
            {
                current.Disable();
                frames.Drop(establishmentId);
            }

            await unitOfWork.SaveChangesAsync(cancellationToken);
            return ToDto(current);
        });

    public async Task<Result<bool>> PushAsync(Guid establishmentId, byte[] data, CancellationToken cancellationToken)
    {
        if (await establishments.GetByIdAsync(establishmentId, cancellationToken) is null)
        {
            return Result<bool>.Failure(CommonErrors.EstablishmentNotFound);
        }

        if (await SettingsOfAsync(establishmentId, cancellationToken) is not { IsEnabled: true })
        {
            return Result<bool>.Failure(AppErrors.Validation("A câmera da cozinha está desativada nesta loja."));
        }

        if (data.Length > KitchenCameraRules.MaxFrameBytes || !KitchenCameraRules.IsJpeg(data))
        {
            return Result<bool>.Failure(AppErrors.Validation("Imagem da câmera inválida."));
        }

        frames.Put(establishmentId, data, clock.UtcNow);
        return true;
    }

    /// <summary>Whether this order may show the kitchen right now.</summary>
    public async Task<bool> IsOfferedAsync(Order order, CancellationToken cancellationToken) =>
        KitchenCameraRules.CanWatch(order.Status)
        && await SettingsOfAsync(order.EstablishmentId, cancellationToken) is { IsEnabled: true };

    public async Task<byte[]?> ViewAsync(string code, CancellationToken cancellationToken)
    {
        var order = await orders.GetByCodeAsync(code, cancellationToken);

        return order is not null && await IsOfferedAsync(order, cancellationToken)
            ? frames.Get(order.EstablishmentId, clock.UtcNow)
            : null;
    }

    private async Task<KitchenCameraSettings?> SettingsOfAsync(Guid establishmentId, CancellationToken cancellationToken) =>
        await settings.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId, cancellationToken);

    private static KitchenCameraDto ToDto(KitchenCameraSettings? current) =>
        new(current?.IsEnabled ?? false, current?.TeamInformedAt is not null);
}
