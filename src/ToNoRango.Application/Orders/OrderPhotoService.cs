using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Common;
using ToNoRango.Application.Media;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Results;

namespace ToNoRango.Application.Orders;

/// <summary>The kitchen photographs the finished order; the customer sees it on the order timeline.</summary>
public sealed class OrderPhotoService(
    IOrderRepository orders,
    MediaService media,
    IUnitOfWork unitOfWork,
    IClock clock)
{
    public Task<Result<Guid>> SetReadyPhotoAsync(Guid orderId, byte[] data, CancellationToken cancellationToken) =>
        Guarded.RunAsync<Guid>(async () =>
        {
            var order = await orders.GetByIdAsync(orderId, cancellationToken);

            if (order is null)
            {
                return Result<Guid>.Failure(AppErrors.NotFound("order.not_found", "Pedido não encontrado."));
            }

            var uploaded = await media.UploadAsync(order.EstablishmentId, data, cancellationToken);

            if (uploaded.IsFailure)
            {
                return Result<Guid>.Failure(uploaded.Error);
            }

            order.SetReadyPhoto(uploaded.Value.Id, clock.UtcNow);
            await unitOfWork.SaveChangesAsync(cancellationToken);
            return uploaded.Value.Id;
        });
}
