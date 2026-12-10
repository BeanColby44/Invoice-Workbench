using System.Data;
using Microsoft.Data.SqlClient;

namespace InvoiceWorkbench;

public sealed partial class SqlInvoiceStore : IInvoiceReportStore
{
    public async Task<InvoiceReport> GetReportAsync(InvoiceReportFilter filter, CancellationToken ct)
    {
        await using var connection = new SqlConnection(connectionString);
        using var command = ReportProcedure(connection, "finance.GetInvoiceReport", filter, InvoiceReport.SupplierLimit + 1);
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);
        var statuses = new List<InvoiceStatusTotal>();
        var suppliers = new List<InvoiceSupplierTotal>();
        while (await reader.ReadAsync(ct))
        {
            if (reader.IsDBNull(0))
                suppliers.Add(new InvoiceSupplierTotal(reader.GetString(1), reader.GetInt64(2), reader.GetDecimal(3),
                    reader.GetDecimal(4), reader.GetDecimal(5)));
            else
                statuses.Add(new InvoiceStatusTotal((ReviewStatus)reader.GetByte(0), reader.GetInt64(2), reader.GetDecimal(5)));
        }
        return new InvoiceReport(statuses, suppliers);
    }

    public async Task<IReadOnlyList<InvoiceExportRow>> ListExportRowsAsync(InvoiceReportFilter filter, CancellationToken ct)
    {
        await using var connection = new SqlConnection(connectionString);
        using var command = ReportProcedure(connection, "finance.ExportInvoiceReport", filter, InvoiceReport.ExportLimit + 1);
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);
        var rows = new List<InvoiceExportRow>();
        while (await reader.ReadAsync(ct))
            rows.Add(new InvoiceExportRow(reader.GetString(0), reader.GetString(1), reader.GetDecimal(2),
                reader.GetDecimal(3), (ReviewStatus)reader.GetByte(4)));
        return rows;
    }

    private static SqlCommand ReportProcedure(SqlConnection connection, string name, InvoiceReportFilter filter, int limit)
    {
        var command = Procedure(connection, name);
        command.Parameters.Add("@Status", SqlDbType.TinyInt).Value = filter.Status.HasValue ? (byte)filter.Status.Value : DBNull.Value;
        command.Parameters.Add("@Supplier", SqlDbType.NVarChar, InvoiceReportFilter.SupplierNameLimit).Value =
            (object?)filter.Supplier ?? DBNull.Value;
        command.Parameters.Add("@Limit", SqlDbType.Int).Value = limit;
        return command;
    }
}
