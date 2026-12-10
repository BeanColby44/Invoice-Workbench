using System.Globalization;
using System.Text;
using Microsoft.VisualBasic.FileIO;

namespace InvoiceWorkbench;

internal static class InvoiceIntakeCsv
{
    public const int MaxBytes = 128 * 1024;
    public const int MaxRows = 200;
    public const decimal MaxAmount = 99_999_999_999_999_999.99m;
    private static readonly string[] Header = ["InvoiceReference", "PurchaseOrderReference", "InvoiceAmount"];
    private static readonly Encoding Utf8 = new UTF8Encoding(false, true);

    public static async Task<(List<InvoiceIntakeRow> Rows, List<InvoiceIntakeIssue> Issues)> ReadAsync(
        IFormFile? file, CancellationToken ct)
    {
        if (file is null || file.Length == 0)
            return ([], [new(null, "Choose a CSV file with at least one invoice.")]);
        if (file.Length > MaxBytes)
            return ([], [new(null, "The CSV file must be 128 KB or smaller.")]);

        var bytes = new byte[(int)file.Length];
        await using var stream = file.OpenReadStream();
        await stream.ReadExactlyAsync(bytes, ct);
        string text;
        try
        {
            text = Utf8.GetString(bytes);
        }
        catch (DecoderFallbackException)
        {
            return ([], [new(null, "Save the CSV file as UTF-8 and try again.")]);
        }

        using var parser = new TextFieldParser(new StringReader(text.TrimStart('\uFEFF')))
        {
            TextFieldType = FieldType.Delimited,
            HasFieldsEnclosedInQuotes = true,
            TrimWhiteSpace = true
        };
        parser.SetDelimiters(",");
        var rows = new List<InvoiceIntakeRow>();
        var issues = new List<InvoiceIntakeIssue>();
        var rowNumber = 1;
        try
        {
            var header = parser.ReadFields();
            if (header is null || !header.SequenceEqual(Header, StringComparer.OrdinalIgnoreCase))
                return ([], [new(1, "Use the header InvoiceReference,PurchaseOrderReference,InvoiceAmount.")]);

            while (!parser.EndOfData)
            {
                ct.ThrowIfCancellationRequested();
                rowNumber++;
                if (rowNumber > MaxRows + 1)
                    return ([], [new(null, "The CSV file can contain up to 200 invoices.")]);

                var fields = parser.ReadFields();
                if (fields?.Length != Header.Length)
                {
                    issues.Add(new(rowNumber, "Provide exactly three fields."));
                    continue;
                }

                var issueCount = issues.Count;
                if (!IsReference(fields[0]))
                    issues.Add(new(rowNumber, "Invoice reference must use 1 to 30 letters, digits, hyphens, underscores or periods."));
                if (!IsReference(fields[1]))
                    issues.Add(new(rowNumber, "Purchase order reference must use 1 to 30 letters, digits, hyphens, underscores or periods."));
                if (!TryReadAmount(fields[2], out var amount))
                    issues.Add(new(rowNumber, "Invoice amount must be a nonnegative USD amount with up to two decimal places, such as 125.00."));
                if (issues.Count == issueCount)
                    rows.Add(new(rowNumber, fields[0].ToUpperInvariant(), fields[1].ToUpperInvariant(), amount));
            }
        }
        catch (MalformedLineException)
        {
            issues.Add(new(rowNumber, "Check the quotation marks and comma separators in this row."));
        }

        if (rowNumber == 1 && issues.Count == 0)
            issues.Add(new(null, "Add at least one invoice below the CSV header."));
        return (rows, issues);
    }

    public static IReadOnlyList<InvoiceIntakeIssue> ValidateRows(IReadOnlyList<InvoiceIntakeRow> rows)
    {
        if (rows.Count is 0 or > MaxRows)
            return [new(null, "Provide between 1 and 200 invoices.")];

        var issues = new List<InvoiceIntakeIssue>();
        var rowNumbers = new HashSet<int>();
        foreach (var row in rows)
        {
            if (row.Row is < 2 or > MaxRows + 1 || !rowNumbers.Add(row.Row) ||
                !IsReference(row.InvoiceReference) || !IsReference(row.PurchaseOrderReference) ||
                row.Amount is < 0 or > MaxAmount || row.Amount != decimal.Round(row.Amount, 2))
            {
                issues.Add(new(row.Row, "Provide a valid invoice reference, purchase order reference and USD amount."));
            }
        }
        return issues;
    }

    private static bool IsReference(string? value) => value is { Length: >= 1 and <= 30 } &&
        value.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.');

    private static bool TryReadAmount(string value, out decimal amount)
    {
        var parts = value.Split('.');
        var parsed = decimal.TryParse(value, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out amount);
        return parts[0].Length > 0 && (parts.Length == 1 || parts is [_, { Length: 1 or 2 }]) &&
            parsed && amount is >= 0 and <= MaxAmount;
    }
}
