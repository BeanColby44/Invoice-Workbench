using System.Data;
using Microsoft.Data.SqlClient;

namespace InvoiceWorkbench;

public sealed partial class SqlInvoiceStore : IInvoiceIntakeStore
{
    public async Task<InvoiceImportResult> ImportAsync(IReadOnlyList<InvoiceIntakeRow> rows, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        var validationIssues = InvoiceIntakeCsv.ValidateRows(rows);
        if (validationIssues.Count != 0)
            return new(null, validationIssues);

        using var table = new DataTable();
        table.Columns.Add("RowNumber", typeof(int));
        table.Columns.Add("InvoiceReference", typeof(string));
        table.Columns.Add("PurchaseOrderReference", typeof(string));
        table.Columns.Add("InvoiceAmount", typeof(decimal));
        foreach (var row in rows)
            table.Rows.Add(row.Row, row.InvoiceReference.ToUpperInvariant(), row.PurchaseOrderReference.ToUpperInvariant(), row.Amount);

        await using var connection = new SqlConnection(connectionString);
        using var command = Procedure(connection, "finance.ImportInvoices");
        var input = command.Parameters.Add("@Rows", SqlDbType.Structured);
        input.TypeName = "finance.InvoiceIntakeRows";
        input.Value = table;
        var batchId = command.Parameters.Add("@BatchId", SqlDbType.BigInt);
        batchId.Direction = ParameterDirection.Output;

        var byRow = rows.ToDictionary(row => row.Row);
        var issues = new List<InvoiceIntakeIssue>();
        await connection.OpenAsync(ct);
        await using (var reader = await command.ExecuteReaderAsync(ct))
        {
            while (await reader.ReadAsync(ct))
            {
                int? rowNumber = reader.IsDBNull(0) ? null : reader.GetInt32(0);
                var row = rowNumber is int number ? byRow.GetValueOrDefault(number) : null;
                var message = reader.GetByte(1) switch
                {
                    1 => $"Invoice reference {row?.InvoiceReference} appears more than once in this file.",
                    2 => $"Invoice reference {row?.InvoiceReference} already exists.",
                    3 => $"Purchase order {row?.PurchaseOrderReference} was not found.",
                    4 => "Provide between 1 and 200 invoices with valid references and amounts.",
                    5 => "Another import is in progress. Submit the file again in a moment.",
                    _ => throw new InvalidOperationException("The import procedure returned an unknown validation result.")
                };
                issues.Add(new(rowNumber, message));
            }
        }
        return new(batchId.Value is long id ? id : null, issues);
    }

    public async Task<IReadOnlyList<InvoiceIntakeBatch>> ListBatchesAsync(long? before, int limit, CancellationToken ct)
    {
        await using var connection = new SqlConnection(connectionString);
        using var command = Procedure(connection, "finance.ListInvoiceIntakeBatches");
        command.Parameters.Add("@BeforeId", SqlDbType.BigInt).Value = before is long id ? id : DBNull.Value;
        command.Parameters.Add("@Limit", SqlDbType.Int).Value = limit;
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);
        var batches = new List<InvoiceIntakeBatch>();
        while (await reader.ReadAsync(ct))
            batches.Add(ReadIntakeBatch(reader));
        return batches;
    }

    public async Task<InvoiceIntakeDetails?> FindBatchAsync(long id, CancellationToken ct)
    {
        await using var connection = new SqlConnection(connectionString);
        using var command = Procedure(connection, "finance.GetInvoiceIntakeBatch");
        command.Parameters.Add("@Id", SqlDbType.BigInt).Value = id;
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct))
            return null;

        var batch = ReadIntakeBatch(reader);
        var lines = new List<InvoiceIntakeLine>();
        do
        {
            lines.Add(new(reader.GetString(4), reader.GetString(5), reader.GetString(6), reader.GetDecimal(7),
                reader.GetDecimal(8), reader.IsDBNull(9) ? null : reader.GetInt64(9)));
        } while (await reader.ReadAsync(ct));
        return new(batch, lines);
    }

    private static InvoiceIntakeBatch ReadIntakeBatch(SqlDataReader reader) => new(reader.GetInt64(0),
        new DateTimeOffset(reader.GetDateTime(1), TimeSpan.Zero), reader.GetInt32(2), reader.GetInt32(3));
}
