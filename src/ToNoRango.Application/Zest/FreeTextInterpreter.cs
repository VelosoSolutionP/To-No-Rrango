namespace ToNoRango.Application.Zest;

/// <summary>What the sales conversation is waiting for, so the model reads the customer's words in context.</summary>
public sealed record InterpretRequest(string StoreName, string Step, string LastPrompt, string Message, IReadOnlyList<string> ItemNames);

/// <summary>
/// WantsToOrder: the customer wants to buy (start or continue the sale).
/// Command: the customer's words turned into something the sales modules understand ("2 Açaí 500ml", "finalizar", "entrega", "1"), or null.
/// </summary>
public sealed record Interpretation(bool WantsToOrder, string? Command);

/// <summary>
/// Language model that understands free speech and picks the module (sell, finish, pay). It never sells by itself:
/// prices, totals and payment are decided by the sales modules, which validate every command.
/// </summary>
public interface IFreeTextInterpreter
{
    bool IsConfigured { get; }

    /// <summary>Null when the model is unavailable: the caller falls back to the rule engine.</summary>
    Task<Interpretation?> InterpretAsync(InterpretRequest request, CancellationToken cancellationToken);
}
