namespace InvoiceWorkbench;

public sealed record InvoiceReportFilter(ReviewStatus? Status, string? Supplier)
{
    public const int SupplierNameLimit = 120;
}

public sealed record InvoiceStatusTotal(ReviewStatus Status, long Count, decimal NetVariance);

public sealed record InvoiceSupplierTotal(string Supplier, long Count, decimal InvoiceTotal, decimal OrderTotal,
    decimal NetVariance);

public sealed record InvoiceReport(IReadOnlyList<InvoiceStatusTotal> Statuses, IReadOnlyList<InvoiceSupplierTotal> Suppliers)
{
    public const int SupplierLimit = 50;
    public const int ExportLimit = 1_000;

    public long TotalCount => Statuses.Sum(total => total.Count);
    public decimal NetVariance => Statuses.Sum(total => total.NetVariance);
}

public sealed record InvoiceExportRow(string Reference, string Supplier, decimal InvoiceAmount, decimal OrderAmount,
    ReviewStatus Status)
{
    public decimal Variance => InvoiceAmount - OrderAmount;
}

public interface IInvoiceReportStore
{
    Task<InvoiceReport> GetReportAsync(InvoiceReportFilter filter, CancellationToken ct);
    Task<IReadOnlyList<InvoiceExportRow>> ListExportRowsAsync(InvoiceReportFilter filter, CancellationToken ct);
}
