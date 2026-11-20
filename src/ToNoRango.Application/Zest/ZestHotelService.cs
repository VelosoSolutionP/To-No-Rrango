using System.Security.Cryptography;
using ToNoRango.Application.Abstractions;
using ToNoRango.Application.Common;
using ToNoRango.Domain.Messaging;
using ToNoRango.SharedKernel.Abstractions;
using ToNoRango.SharedKernel.Results;

namespace ToNoRango.Application.Zest;

/// <summary>An AI of the ZEST Hotel the store may pick. IsDev marks the engineering AIs.</summary>
public sealed record HotelBotDto(string Id, string Name, string Specialty, bool IsDev);

public sealed record HotelSelectRequest(string? BotId);

public sealed record StoreCnpjRequest(string? Cnpj);

/// <summary>A dev AI hired in the Hotel, pushed by ZEST. Matched to the store by CNPJ.</summary>
public sealed record DevInstanceRequest(string Cnpj, string BotId, string BotName, string? Stack);

public sealed record DevInstanceReceivedDto(Guid EstablishmentId, string StoreName);

public sealed record HotelChoiceDto(bool Configured, string? Error, string? SelectedId, string? SelectedName, IReadOnlyList<HotelBotDto> Bots, string? StoreCnpj = null);

/// <summary>Reads the approved AIs of the ZEST Hotel. Read-only: nothing here changes the Hotel.</summary>
public interface IHotelCatalog
{
    bool IsConfigured { get; }

    Task<IReadOnlyList<HotelBotDto>> ListApprovedAsync(CancellationToken cancellationToken);
}

public sealed class ZestHotelService(
    IHotelCatalog catalog,
    IRepository<WhatsAppSettings> settings,
    IEstablishmentRepository establishments,
    ISecretProtector protector,
    IUnitOfWork unitOfWork,
    IClock clock)
{
    public Task<Result<HotelChoiceDto>> GetAsync(Guid establishmentId, CancellationToken cancellationToken) =>
        Guarded.RunAsync<HotelChoiceDto>(async () =>
        {
            var current = await settings.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId, cancellationToken);
            var cnpj = (await establishments.GetByIdAsync(establishmentId, cancellationToken))?.Cnpj;

            if (!catalog.IsConfigured)
            {
                return new HotelChoiceDto(false, "Hotel do ZEST não configurado (Zest__HotelUrl).", current?.HotelBotId, current?.HotelBotName, [], cnpj);
            }

            try
            {
                return new HotelChoiceDto(true, null, current?.HotelBotId, current?.HotelBotName, await catalog.ListApprovedAsync(cancellationToken), cnpj);
            }
            catch (Exception exception) when (exception is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException)
            {
                return new HotelChoiceDto(true, "Não consegui ler o Hotel do ZEST agora: " + exception.Message, current?.HotelBotId, current?.HotelBotName, [], cnpj);
            }
        });

    /// <summary>Empty bot id clears the choice. A non-empty id must be an approved AI of the Hotel.</summary>
    public Task<Result<HotelChoiceDto>> SelectAsync(Guid establishmentId, string? botId, CancellationToken cancellationToken) =>
        Guarded.RunAsync<HotelChoiceDto>(async () =>
        {
            var establishment = await establishments.GetByIdAsync(establishmentId, cancellationToken);

            if (establishment is null)
            {
                return Result<HotelChoiceDto>.Failure(CommonErrors.EstablishmentNotFound);
            }

            HotelBotDto? bot = null;

            if (!string.IsNullOrWhiteSpace(botId))
            {
                var bots = catalog.IsConfigured ? await catalog.ListApprovedAsync(cancellationToken) : [];
                bot = bots.FirstOrDefault(item => item.Id == botId.Trim());

                if (bot is null)
                {
                    return Result<HotelChoiceDto>.Failure(Error.Validation("zest.hotel_bot_not_found", "Essa IA não está aprovada no Hotel do ZEST."));
                }
            }

            var current = await settings.FirstOrDefaultAsync(item => item.EstablishmentId == establishmentId, cancellationToken);

            if (current is null)
            {
                // The choice does not depend on WhatsApp being set up: the row is created disabled.
                var token = Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(24));
                current = new WhatsAppSettings(establishment.TenantId, establishment.Id, protector.Protect(token), clock.UtcNow);
                settings.Add(current);
            }

            current.SetHotelBot(bot?.Id, bot?.Name, clock.UtcNow);
            await unitOfWork.SaveChangesAsync(cancellationToken);
            return await GetAsync(establishmentId, cancellationToken);
        });

    public Task<Result<HotelChoiceDto>> SetCnpjAsync(Guid establishmentId, string? cnpj, CancellationToken cancellationToken) =>
        Guarded.RunAsync<HotelChoiceDto>(async () =>
        {
            var establishment = await establishments.GetByIdAsync(establishmentId, cancellationToken);

            if (establishment is null)
            {
                return Result<HotelChoiceDto>.Failure(CommonErrors.EstablishmentNotFound);
            }

            try
            {
                establishment.SetCnpj(cnpj, clock.UtcNow);
            }
            catch (ArgumentException)
            {
                return Result<HotelChoiceDto>.Failure(Error.Validation("establishment.cnpj_invalid", "CNPJ inválido."));
            }

            await unitOfWork.SaveChangesAsync(cancellationToken);
            return await GetAsync(establishmentId, cancellationToken);
        });

    /// <summary>Called by ZEST when a dev AI is hired: the store with that CNPJ gets the AI selected.</summary>
    public Task<Result<DevInstanceReceivedDto>> ReceiveDevInstanceAsync(DevInstanceRequest request, CancellationToken cancellationToken) =>
        Guarded.RunAsync<DevInstanceReceivedDto>(async () =>
        {
            var digits = new string((request.Cnpj ?? string.Empty).Where(char.IsDigit).ToArray());

            if (digits.Length != 14 || string.IsNullOrWhiteSpace(request.BotId))
            {
                return Result<DevInstanceReceivedDto>.Failure(Error.Validation("zest.dev_instance_invalid", "Informe CNPJ e IA."));
            }

            var match = (await establishments.ListAsync(cancellationToken)).FirstOrDefault(item => item.Cnpj == digits);

            if (match is null)
            {
                return Result<DevInstanceReceivedDto>.Failure(Error.NotFound("zest.store_cnpj_not_found", "Nenhuma loja com esse CNPJ no To-No-Rango."));
            }

            var current = await settings.FirstOrDefaultAsync(item => item.EstablishmentId == match.Id, cancellationToken);

            if (current is null)
            {
                var token = Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(24));
                current = new WhatsAppSettings(match.TenantId, match.Id, protector.Protect(token), clock.UtcNow);
                settings.Add(current);
            }

            current.SetHotelBot(request.BotId, request.BotName, clock.UtcNow);
            await unitOfWork.SaveChangesAsync(cancellationToken);
            return new DevInstanceReceivedDto(match.Id, match.Name);
        });
}
