namespace InvoiceWorkbench;

public sealed partial class DemoInvoiceStore : IInvoiceReportStore
{
    public Task<InvoiceReport> GetReportAsync(InvoiceReportFilter filter, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        Invoice[] snapshot;
        lock (gate)
        {
            snapshot = ReportInvoices(filter).ToArray();
        }

        var statuses = snapshot.GroupBy(invoice => invoice.Status)
            .Select(group => new InvoiceStatusTotal(group.Key, group.LongCount(), group.Sum(invoice => invoice.Variance)))
            .ToArray();
        var suppliers = snapshot.GroupBy(invoice => invoice.Supplier, StringComparer.OrdinalIgnoreCase)
            .Select(group => new InvoiceSupplierTotal(group.Key, group.LongCount(), group.Sum(invoice => invoice.InvoiceAmount),
                group.Sum(invoice => invoice.OrderAmount), group.Sum(invoice => invoice.Variance)))
            .OrderByDescending(total => Math.Abs(total.NetVariance))
            .ThenBy(total => total.Supplier, StringComparer.OrdinalIgnoreCase)
            .Take(InvoiceReport.SupplierLimit + 1)
            .ToArray();
        return Task.FromResult(new InvoiceReport(statuses, suppliers));
    }

    public Task<IReadOnlyList<InvoiceExportRow>> ListExportRowsAsync(InvoiceReportFilter filter, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        lock (gate)
        {
            IReadOnlyList<InvoiceExportRow> rows = ReportInvoices(filter)
                .OrderByDescending(invoice => invoice.Id)
                .Take(InvoiceReport.ExportLimit + 1)
                .Select(invoice => new InvoiceExportRow(invoice.Reference, invoice.Supplier, invoice.InvoiceAmount,
                    invoice.OrderAmount, invoice.Status))
                .ToArray();
            return Task.FromResult(rows);
        }
    }

    private IEnumerable<Invoice> ReportInvoices(InvoiceReportFilter filter) => invoices.Values.Where(invoice =>
        (filter.Status is null || invoice.Status == filter.Status) &&
        (filter.Supplier is null || invoice.Supplier.Contains(filter.Supplier, StringComparison.OrdinalIgnoreCase)));
}
