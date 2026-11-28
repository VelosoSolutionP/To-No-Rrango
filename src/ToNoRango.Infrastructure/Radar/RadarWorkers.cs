using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using ToNoRango.Application.Abstractions;
using ToNoRango.Domain.Radar;
using ToNoRango.Infrastructure.Persistence;
using ToNoRango.SharedKernel.Abstractions;

namespace ToNoRango.Infrastructure.Radar;

/// <summary>Coleta periódica dos mercados online. Cada mercado tem seu circuit breaker: um bloqueio não trava os outros.</summary>
public sealed class RadarCollectorWorker(
    IServiceScopeFactory scopes,
    IHttpClientFactory httpFactory,
    RadarOptions options,
    ILogger<RadarCollectorWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        // Deixa a API subir antes da primeira rodada.
        await Task.Delay(TimeSpan.FromSeconds(30), stoppingToken);

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                using var scope = scopes.CreateScope();
                var radar = scope.ServiceProvider.GetRequiredService<RadarService>();
                var alerts = await radar.CollectOnlineAsync(httpFactory, Task.Delay, stoppingToken);

                if (alerts > 0)
                {
                    logger.LogInformation("Radar: {Alerts} novo(s) alerta(s) na rodada de coleta", alerts);
                }
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                logger.LogError(exception, "A rodada de coleta do Radar falhou");
            }

            await Task.Delay(TimeSpan.FromMinutes(Math.Max(options.CollectEveryMinutes, 5)), stoppingToken);
        }
    }
}

/// <summary>
/// Fila de envio do "mimo": um cliente por vez, com 4 a 10 s aleatórios entre um e outro (anti-ban).
/// Tenta de novo uma mensagem que falhou, até 3 vezes.
/// </summary>
public sealed class RadarDispatchWorker(
    IServiceScopeFactory scopes,
    IWhatsAppSender sender,
    RadarOptions options,
    IClock clock,
    ILogger<RadarDispatchWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!sender.IsConfigured || string.IsNullOrWhiteSpace(options.InstanceName))
        {
            return;
        }

        while (!stoppingToken.IsCancellationRequested)
        {
            var sentOne = false;

            try
            {
                sentOne = await SendNextAsync(stoppingToken);
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                logger.LogError(exception, "O envio do Radar falhou");
            }

            await Task.Delay(sentOne ? TimeSpan.FromMilliseconds(Random.Shared.Next(4000, 10001)) : TimeSpan.FromSeconds(5), stoppingToken);
        }
    }

    private async Task<bool> SendNextAsync(CancellationToken ct)
    {
        using var scope = scopes.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<ToNoRangoDbContext>();

        var dispatch = await db.Set<RadarDispatch>()
            .Where(item => item.Status == RadarDispatchStatus.Pending)
            .OrderBy(item => item.CreatedAt)
            .FirstOrDefaultAsync(ct);

        if (dispatch is null)
        {
            return false;
        }

        try
        {
            var apiKey = options.ApiKey ?? sender.PlatformApiKey ?? throw new InvalidOperationException("Sem chave da Evolution para o Radar.");
            await sender.SendTextAsync(options.InstanceName!, apiKey, dispatch.Phone, dispatch.Text, ct);
            dispatch.MarkSent(clock.UtcNow);
        }
        catch (Exception exception) when (exception is HttpRequestException or InvalidOperationException or TaskCanceledException && !ct.IsCancellationRequested)
        {
            dispatch.MarkFailed(exception.Message);
            logger.LogWarning(exception, "Não consegui enviar o alerta do Radar {DispatchId}", dispatch.Id);
        }

        // O alerta fica "enviado" quando não sobra nenhum envio pendente.
        await db.SaveChangesAsync(ct);

        if (!await db.Set<RadarDispatch>().AnyAsync(item => item.AlertId == dispatch.AlertId && item.Status == RadarDispatchStatus.Pending, ct))
        {
            var alert = await db.Set<RadarAlert>().FirstOrDefaultAsync(item => item.Id == dispatch.AlertId, ct);
            alert?.MarkDispatched(clock.UtcNow);
            await db.SaveChangesAsync(ct);
        }

        return true;
    }
}
