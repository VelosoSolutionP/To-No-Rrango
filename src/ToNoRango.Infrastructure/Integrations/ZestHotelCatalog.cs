using System.Net.Http.Headers;
using System.Text.Json;
using Microsoft.Extensions.Configuration;
using ToNoRango.Application.Zest;

namespace ToNoRango.Infrastructure.Integrations;

/// <summary>Reads GET /crm/api/hotel of ZEST with a read-only service key and keeps only approved AIs.</summary>
public sealed class ZestHotelCatalog(HttpClient http, IConfiguration configuration) : IHotelCatalog
{
    public bool IsConfigured => http.BaseAddress is not null;

    public async Task<IReadOnlyList<HotelBotDto>> ListApprovedAsync(CancellationToken cancellationToken)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, "crm/api/hotel");
        var key = configuration["Zest:HotelKey"];

        if (!string.IsNullOrWhiteSpace(key))
        {
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", key);
        }

        using var response = await http.SendAsync(request, cancellationToken);
        response.EnsureSuccessStatusCode();
        using var document = await JsonDocument.ParseAsync(await response.Content.ReadAsStreamAsync(cancellationToken), cancellationToken: cancellationToken);
        var result = new List<HotelBotDto>();

        if (!document.RootElement.TryGetProperty("bots", out var bots) || bots.ValueKind != JsonValueKind.Array)
        {
            return result;
        }

        foreach (var bot in bots.EnumerateArray())
        {
            if (Text(bot, "estado") != "homologado")
            {
                continue;
            }

            var id = Text(bot, "agenteId");
            var dev = bot.TryGetProperty("preparacao", out var prep) && prep.ValueKind == JsonValueKind.Object
                && prep.TryGetProperty("trilhaDev", out var flag) && flag.ValueKind == JsonValueKind.True;

            if (id.Length > 0)
            {
                result.Add(new HotelBotDto(id, Text(bot, "nome") is { Length: > 0 } name ? name : id, Text(bot, "especialidade"), dev));
            }
        }

        return result.OrderByDescending(item => item.IsDev).ThenBy(item => item.Name).ToList();
    }

    private static string Text(JsonElement element, string name) =>
        element.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() ?? string.Empty : string.Empty;
}
