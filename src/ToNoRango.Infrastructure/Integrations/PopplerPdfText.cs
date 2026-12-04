using System.ComponentModel;
using System.Diagnostics;
using System.Text;
using Microsoft.Extensions.Logging;
using ToNoRango.Application.Inventory;

namespace ToNoRango.Infrastructure.Integrations;

/// <summary>PDF to text with pdftotext (poppler), reading from memory so nothing is left on disk.</summary>
public sealed class PopplerPdfText(ILogger<PopplerPdfText> logger) : IPdfText
{
    private const int MaxCharacters = 400_000;

    public async Task<string?> ExtractAsync(byte[] pdf, CancellationToken cancellationToken)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(15));
        var start = new ProcessStartInfo("pdftotext", ["-layout", "-enc", "UTF-8", "-l", "20", "-", "-"])
        {
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            UseShellExecute = false
        };

        Process? process = null;

        try
        {
            process = Process.Start(start);

            if (process is null)
            {
                return null;
            }

            var output = process.StandardOutput.ReadToEndAsync(timeout.Token);
            var errors = process.StandardError.ReadToEndAsync(timeout.Token);
            await process.StandardInput.BaseStream.WriteAsync(pdf, timeout.Token);
            process.StandardInput.Close();
            var text = await output;
            await errors;
            await process.WaitForExitAsync(timeout.Token);

            return process.ExitCode == 0 && !string.IsNullOrWhiteSpace(text)
                ? text.Length > MaxCharacters ? text[..MaxCharacters] : text
                : null;
        }
        catch (Exception exception) when (exception is Win32Exception or IOException or OperationCanceledException && !cancellationToken.IsCancellationRequested)
        {
            logger.LogWarning(exception, "Não foi possível ler o PDF do fornecedor");
            return null;
        }
        finally
        {
            if (process is { HasExited: false })
            {
                process.Kill(true);
            }

            process?.Dispose();
        }
    }
}
