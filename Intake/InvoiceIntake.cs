namespace InvoiceWorkbench;

public sealed record PurchaseOrder(string Reference, string Supplier, decimal Amount);
public sealed record InvoiceIntakeRow(int Row, string InvoiceReference, string PurchaseOrderReference, decimal Amount);
public sealed record InvoiceIntakeIssue(int? Row, string Message);
public sealed record InvoiceImportResult(long? BatchId, IReadOnlyList<InvoiceIntakeIssue> Issues);
public sealed record InvoiceIntakeBatch(long Id, DateTimeOffset ImportedAtUtc, int MatchedCount, int ExceptionCount);
public sealed record InvoiceIntakeLine(string InvoiceReference, string PurchaseOrderReference, string Supplier,
    decimal InvoiceAmount, decimal OrderAmount, long? ExceptionId);
public sealed record InvoiceIntakeDetails(InvoiceIntakeBatch Batch, IReadOnlyList<InvoiceIntakeLine> Lines);

public interface IInvoiceIntakeStore
{
    Task<InvoiceImportResult> ImportAsync(IReadOnlyList<InvoiceIntakeRow> rows, CancellationToken ct);
    Task<IReadOnlyList<InvoiceIntakeBatch>> ListBatchesAsync(long? before, int limit, CancellationToken ct);
    Task<InvoiceIntakeDetails?> FindBatchAsync(long id, CancellationToken ct);
}
