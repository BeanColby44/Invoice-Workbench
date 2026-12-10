using System.Data;
using Microsoft.Data.SqlClient;

namespace InvoiceWorkbench;

public sealed partial class SqlInvoiceStore(string connectionString) : IInvoiceStore
{
    public async Task<IReadOnlyList<Invoice>> ListAsync(ReviewStatus? status, long? before, string? referencePrefix,
        int limit, CancellationToken ct)
    {
        await using var connection = new SqlConnection(connectionString);
        using var command = Procedure(connection, "finance.ListInvoiceExceptions");
        command.Parameters.Add("@Status", SqlDbType.TinyInt).Value = status.HasValue ? (object)(byte)status.Value : DBNull.Value;
        command.Parameters.Add("@BeforeId", SqlDbType.BigInt).Value = before.HasValue ? (object)before.Value : DBNull.Value;
        command.Parameters.Add("@Limit", SqlDbType.Int).Value = limit;
        command.Parameters.Add("@ReferencePrefix", SqlDbType.NVarChar, 30).Value = (object?)referencePrefix ?? DBNull.Value;
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);
        var invoices = new List<Invoice>();
        while (await reader.ReadAsync(ct))
            invoices.Add(ReadInvoice(reader));
        return invoices;
    }

    public async Task<InvoiceDetail?> FindAsync(long id, CancellationToken ct)
    {
        await using var connection = new SqlConnection(connectionString);
        using var command = Procedure(connection, "finance.GetInvoiceException");
        command.Parameters.Add("@Id", SqlDbType.BigInt).Value = id;
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct))
            return null;

        var invoice = ReadInvoice(reader);
        var history = new List<ReviewEntry>();
        do
        {
            if (!reader.IsDBNull(7))
            {
                var reviewedAt = new DateTimeOffset(reader.GetDateTime(11), TimeSpan.Zero);
                history.Add(new ReviewEntry((ReviewStatus)reader.GetByte(8), (ReviewStatus)reader.GetByte(9),
                    reader.GetString(10), reviewedAt));
            }
        } while (await reader.ReadAsync(ct));
        return new InvoiceDetail(invoice, history);
    }

    public async Task<ReviewResult> ReviewAsync(long id, byte[] version, ReviewStatus status, string note, CancellationToken ct)
    {
        await using var connection = new SqlConnection(connectionString);
        using var command = Procedure(connection, "finance.ReviewInvoiceException");
        command.Parameters.Add("@Id", SqlDbType.BigInt).Value = id;
        command.Parameters.Add("@ExpectedVersion", SqlDbType.VarBinary, -1).Value = version;
        command.Parameters.Add("@NewStatus", SqlDbType.TinyInt).Value = (byte)status;
        command.Parameters.Add("@Note", SqlDbType.NVarChar, -1).Value = note;
        var result = command.Parameters.Add("@Result", SqlDbType.TinyInt);
        result.Direction = ParameterDirection.Output;
        await connection.OpenAsync(ct);
        await command.ExecuteNonQueryAsync(ct);
        return (ReviewResult)(byte)result.Value;
    }

    private static SqlCommand Procedure(SqlConnection connection, string name) =>
        new(name, connection) { CommandType = CommandType.StoredProcedure };

    private static Invoice ReadInvoice(SqlDataReader reader) => new(
        reader.GetInt64(0), reader.GetString(1), reader.GetString(2), reader.GetDecimal(3),
        reader.GetDecimal(4), (ReviewStatus)reader.GetByte(5), reader.GetFieldValue<byte[]>(6));
}
