using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging;
using ToNoRango.Application.Zest;

namespace ToNoRango.Infrastructure.Integrations;

/// <summary>Claude reads the customer's free text and answers with a forced tool call: no free-form text to parse.</summary>
public sealed class AnthropicInterpreter(HttpClient http, IConfiguration configuration, ILogger<AnthropicInterpreter> logger) : IFreeTextInterpreter
{
    private const string System = """
        Você é o cérebro de entendimento do atendente de WhatsApp de uma loja de delivery brasileira.
        O cliente escreve de forma livre. Você NÃO conversa e NÃO vende: você só traduz o que o cliente quis dizer
        para um comando que os módulos de venda entendem. Preço, total e pagamento são decididos pelos módulos.

        Regras do comando (campo "command"):
        - Se a última pergunta do atendente é uma lista numerada (categorias, itens, opções, pagamento), devolva o NÚMERO da opção que o cliente quis.
        - Para pedir um produto direto, devolva "<quantidade> <nome exato do produto da lista de produtos>", ex: "2 Açaí 500ml". Sem quantidade, só o nome.
        - Adicionar mais coisas: "adicionar". Terminar o pedido / ir pagar: "finalizar".
        - Entrega ou retirada: "entrega" ou "retirada".
        - Confirmar o resumo: "confirmar". Mudar algo no resumo: "alterar". Em pergunta de sim/não: "sim" ou "nao".
        - CEP: só os 8 dígitos. Não sabe o CEP: "sem cep". Número da casa, complemento, referência, nome, troco: o valor que o cliente deu, curto e limpo.
        - Cancelar tudo: "cancelar". Voltar um passo: "voltar". Quer falar com pessoa: "atendente".
        - Se o cliente fez uma pergunta, reclamou ou falou de outra coisa (preço, horário, status do pedido), command = null.

        "wants_to_order" é true quando o cliente quer comprar/continuar o pedido (inclui citar um produto: "açaí", "manda um combo", "bora"),
        e false para dúvidas, status de pedido, cumprimento solto, agradecimento ou reclamação.
        """;

    public bool IsConfigured => !string.IsNullOrWhiteSpace(configuration["Ai:ApiKey"]);

    public async Task<Interpretation?> InterpretAsync(InterpretRequest request, CancellationToken cancellationToken)
    {
        if (!IsConfigured)
        {
            return null;
        }

        var user = $"Loja: {request.StoreName}\nEtapa atual: {request.Step}\nÚltima mensagem do atendente:\n\"\"\"\n{request.LastPrompt}\n\"\"\"\n"
            + $"Produtos disponíveis: {string.Join(" | ", request.ItemNames)}\n\nMensagem do cliente: {request.Message}";

        var body = new JsonObject
        {
            ["model"] = configuration["Ai:Model"] ?? "claude-haiku-5-5",
            ["max_tokens"] = 200,
            ["system"] = System,
            ["tools"] = new JsonArray(new JsonObject
            {
                ["name"] = "entender",
                ["description"] = "Registra o que o cliente quis dizer.",
                ["input_schema"] = new JsonObject
                {
                    ["type"] = "object",
                    ["properties"] = new JsonObject
                    {
                        ["wants_to_order"] = new JsonObject { ["type"] = "boolean" },
                        ["command"] = new JsonObject { ["type"] = new JsonArray("string", "null") }
                    },
                    ["required"] = new JsonArray("wants_to_order", "command")
                }
            }),
            ["tool_choice"] = new JsonObject { ["type"] = "tool", ["name"] = "entender" },
            ["messages"] = new JsonArray(new JsonObject { ["role"] = "user", ["content"] = user })
        };

        try
        {
            using var message = new HttpRequestMessage(HttpMethod.Post, "v1/messages") { Content = JsonContent.Create(body) };
            message.Headers.Add("x-api-key", configuration["Ai:ApiKey"]);
            message.Headers.Add("anthropic-version", "2023-06-01");
            using var response = await http.SendAsync(message, cancellationToken);

            if (!response.IsSuccessStatusCode)
            {
                logger.LogWarning("IA de entendimento respondeu {Status}", (int)response.StatusCode);
                return null;
            }

            using var document = await JsonDocument.ParseAsync(await response.Content.ReadAsStreamAsync(cancellationToken), cancellationToken: cancellationToken);

            foreach (var block in document.RootElement.GetProperty("content").EnumerateArray())
            {
                if (block.TryGetProperty("type", out var type) && type.GetString() == "tool_use")
                {
                    var input = block.GetProperty("input");
                    var command = input.TryGetProperty("command", out var value) && value.ValueKind == JsonValueKind.String ? value.GetString()?.Trim() : null;

                    return new Interpretation(
                        input.TryGetProperty("wants_to_order", out var order) && order.ValueKind == JsonValueKind.True,
                        string.IsNullOrWhiteSpace(command) ? null : command);
                }
            }
        }
        catch (Exception exception) when (exception is HttpRequestException or TaskCanceledException or JsonException or KeyNotFoundException)
        {
            logger.LogWarning(exception, "IA de entendimento indisponível, usando as regras");
        }

        return null;
    }
}
