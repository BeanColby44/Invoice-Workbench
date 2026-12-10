using System.Globalization;
using System.Text;

namespace InvoiceWorkbench;

internal static class InvoiceReportCsv
{
    public static byte[] Encode(IReadOnlyList<InvoiceExportRow> rows)
    {
        var csv = new StringBuilder("\uFEFFInvoiceReference,Supplier,InvoiceAmount,OrderAmount,Variance,Status\r\n");
        foreach (var row in rows)
        {
            AppendText(csv, row.Reference).Append(',');
            AppendText(csv, row.Supplier).Append(',');
            csv.Append(row.InvoiceAmount.ToString("F2", CultureInfo.InvariantCulture)).Append(',');
            csv.Append(row.OrderAmount.ToString("F2", CultureInfo.InvariantCulture)).Append(',');
            csv.Append(row.Variance.ToString("F2", CultureInfo.InvariantCulture)).Append(',');
            csv.Append(row.Status).Append("\r\n");
        }
        return Encoding.UTF8.GetBytes(csv.ToString());
    }

    private static StringBuilder AppendText(StringBuilder csv, string value)
    {
        csv.Append('"');
        if (StartsWithFormula(value))
            csv.Append('\'');
        return csv.Append(value.Replace("\"", "\"\"")).Append('"');
    }

    private static bool StartsWithFormula(string value)
    {
        foreach (var character in value)
        {
            if (character is '\t' or '\r' or '\n')
                return true;
            if (char.IsWhiteSpace(character) || char.IsControl(character) ||
                char.GetUnicodeCategory(character) == UnicodeCategory.Format)
                continue;
            return "=+-@＝＋－＠".Contains(character);
        }
        return false;
    }
}
