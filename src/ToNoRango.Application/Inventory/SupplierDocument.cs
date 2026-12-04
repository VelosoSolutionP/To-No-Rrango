using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using ToNoRango.Application.Zest;
using ToNoRango.Domain.Inventory;

namespace ToNoRango.Application.Inventory;

/// <summary>Text of a PDF, or null when it cannot be read (scanned pages, broken file).</summary>
public interface IPdfText
{
    Task<string?> ExtractAsync(byte[] pdf, CancellationToken cancellationToken);
}

/// <summary>Reads the supplier's attached quote and checks it against the prices typed in the form.</summary>
public static partial class SupplierDocument
{
    public const int MaxBytes = 5 * 1024 * 1024;
    private const int MaxEntryBytes = 10 * 1024 * 1024;

    /// <summary>Decided by the content; the name only tells text files apart. Null means not accepted.</summary>
    public static string? TypeOf(byte[] data, string fileName)
    {
        if (data.Length < 4)
        {
            return null;
        }

        if (data.AsSpan(0, 4).SequenceEqual("%PDF"u8))
        {
            return "application/pdf";
        }

        if (data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF)
        {
            return "image/jpeg";
        }

        if (data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47)
        {
            return "image/png";
        }

        var extension = Path.GetExtension(fileName).ToLowerInvariant();

        if (data[0] == 0x50 && data[1] == 0x4B)
        {
            return extension == ".xlsx" ? "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" : null;
        }

        if (Array.IndexOf(data, (byte)0) >= 0)
        {
            return null;
        }

        return extension switch { ".xml" => "application/xml", ".csv" => "text/csv", ".txt" => "text/plain", _ => null };
    }

    /// <summary>The lines of the document, or null when a machine cannot read it (photo, scan).</summary>
    public static async Task<IReadOnlyList<string>?> LinesAsync(byte[] data, string type, IPdfText pdf, CancellationToken cancellationToken)
    {
        try
        {
            var text = type switch
            {
                "application/pdf" => await pdf.ExtractAsync(data, cancellationToken),
                "text/csv" or "text/plain" => Decode(data),
                "application/xml" => FromXml(data),
                "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" => FromSpreadsheet(data),
                _ => null
            };

            var lines = text?.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).Take(5000).ToList();
            return lines is { Count: > 0 } ? lines : null;
        }
        catch (Exception exception) when (exception is InvalidDataException or XmlException or IOException)
        {
            return null;
        }
    }

    public static IReadOnlyList<DocumentCheckLine> Check(IReadOnlyList<string>? lines, IReadOnlyList<QuoteLine> requested, IReadOnlyDictionary<Guid, long> typed)
    {
        var read = lines?.Select(line => (Words: ZestBrain.Normalize(line).Split(' ').ToHashSet(StringComparer.Ordinal), Values: Amounts(line))).ToList();
        var checks = new List<DocumentCheckLine>();

        foreach (var item in requested.Where(item => typed.ContainsKey(item.Id)))
        {
            if (read is null)
            {
                checks.Add(new DocumentCheckLine(item.Id, DocumentVerdict.Unreadable, null));
                continue;
            }

            var words = ZestBrain.Normalize(item.Name).Split(' ', StringSplitOptions.RemoveEmptyEntries).Where(word => word.Length > 1).Distinct().ToList();
            var price = typed[item.Id];
            var total = PurchasePlanner.Total(item.Quantity, price);
            var matches = read
                .Select(line => (line.Values, Score: words.Count == 0 ? 0 : (double)words.Count(line.Words.Contains) / words.Count))
                .Where(line => line.Score >= 0.6 && line.Values.Count > 0)
                .ToList();

            if (matches.Count == 0)
            {
                checks.Add(new DocumentCheckLine(item.Id, DocumentVerdict.NotFound, null));
                continue;
            }

            var top = matches.Max(line => line.Score);
            var values = matches.Where(line => line.Score >= top).SelectMany(line => line.Values).ToList();

            checks.Add(values.Contains(price) || values.Contains(total)
                ? new DocumentCheckLine(item.Id, DocumentVerdict.Confirmed, price)
                : new DocumentCheckLine(item.Id, DocumentVerdict.Differs, values.OrderBy(value => Math.Abs(value - price)).First()));
        }

        return checks;
    }

    private static List<long> Amounts(string line) => Money().Matches(line)
        .Select(match => match.Value)
        .Select(value => value.Contains(',') ? value.Replace(".", string.Empty).Replace(',', '.') : value)
        .Select(value => decimal.TryParse(value, NumberStyles.Number, CultureInfo.InvariantCulture, out var amount) && amount is > 0 and < 10_000_000
            ? (long)Math.Round(amount * 100, MidpointRounding.AwayFromZero)
            : 0)
        .Where(value => value > 0)
        .ToList();

    [GeneratedRegex(@"(?<![\d.,])(\d{1,3}(\.\d{3})+,\d{2}|\d+,\d{2}|\d+\.\d{2})(?![\d]|[.,]\d)")]
    private static partial Regex Money();

    private static string Decode(byte[] data)
    {
        try
        {
            return new UTF8Encoding(false, true).GetString(data);
        }
        catch (DecoderFallbackException)
        {
            // Spreadsheets exported in Brazil usually come in Latin-1.
            return Encoding.Latin1.GetString(data);
        }
    }

    /// <summary>An electronic invoice gives product and unit price; any other XML is read element by element.</summary>
    private static string FromXml(byte[] data)
    {
        using var stream = new MemoryStream(data);
        using var reader = XmlReader.Create(stream, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null });
        var document = XDocument.Load(reader);
        var products = document.Descendants().Where(element => element.Name.LocalName == "prod").ToList();

        if (products.Count == 0)
        {
            return string.Join('\n', document.Descendants().Where(element => element.HasElements).Select(element => string.Join(' ', element.Elements().Where(child => !child.HasElements).Select(child => child.Value))));
        }

        string Value(XElement product, string name) => product.Elements().FirstOrDefault(element => element.Name.LocalName == name)?.Value ?? string.Empty;

        return string.Join('\n', products.Select(product =>
            $"{Value(product, "xProd")} {Rounded(Value(product, "vUnCom"))} {Value(product, "vProd")}"));
    }

    private static string FromSpreadsheet(byte[] data)
    {
        using var stream = new MemoryStream(data);
        using var zip = new ZipArchive(stream, ZipArchiveMode.Read);

        XDocument? Open(ZipArchiveEntry? entry)
        {
            if (entry is null)
            {
                return null;
            }

            if (entry.Length > MaxEntryBytes)
            {
                throw new InvalidDataException("Planilha grande demais.");
            }

            using var content = entry.Open();
            using var reader = XmlReader.Create(content, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null });
            return XDocument.Load(reader);
        }

        var shared = Open(zip.GetEntry("xl/sharedStrings.xml"))?.Root?.Elements()
            .Select(item => string.Concat(item.Descendants().Where(element => element.Name.LocalName == "t").Select(element => element.Value)))
            .ToList() ?? [];
        var rows = new List<string>();

        foreach (var sheet in zip.Entries.Where(entry => entry.FullName.StartsWith("xl/worksheets/", StringComparison.Ordinal) && entry.FullName.EndsWith(".xml", StringComparison.Ordinal)).Take(5))
        {
            foreach (var row in Open(sheet)!.Descendants().Where(element => element.Name.LocalName == "row"))
            {
                rows.Add(string.Join(" ; ", row.Elements().Select(cell =>
                {
                    var type = cell.Attribute("t")?.Value;
                    var value = cell.Elements().FirstOrDefault(element => element.Name.LocalName == "v")?.Value;

                    if (type == "inlineStr")
                    {
                        return string.Concat(cell.Descendants().Where(element => element.Name.LocalName == "t").Select(element => element.Value));
                    }

                    if (type == "s")
                    {
                        return int.TryParse(value, out var index) && index >= 0 && index < shared.Count ? shared[index] : string.Empty;
                    }

                    return type is null or "n" ? Rounded(value) : value ?? string.Empty;
                })));
            }
        }

        return string.Join('\n', rows.Select(row => row.ReplaceLineEndings(" ")));
    }

    private static string Rounded(string? number) =>
        decimal.TryParse(number, NumberStyles.Float, CultureInfo.InvariantCulture, out var value)
            ? value.ToString("0.00", CultureInfo.InvariantCulture)
            : number ?? string.Empty;
}
