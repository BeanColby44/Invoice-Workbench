namespace InvoiceWorkbench;

public sealed partial class DemoInvoiceStore : IInvoiceIntakeStore
{
    private static readonly Dictionary<string, PurchaseOrder> purchaseOrders = new(StringComparer.OrdinalIgnoreCase)
    {
        ["PO-1001"] = new("PO-1001", "Cedar Office Supply", 125.00m),
        ["PO-1002"] = new("PO-1002", "Harbor Freight Services", 180.00m),
        ["PO-1003"] = new("PO-1003", "Marlowe Packaging", 240.00m),
        ["PO-1004"] = new("PO-1004", "Aster Facilities", 95.00m)
    };

    private readonly Dictionary<long, InvoiceIntakeDetails> intakeBatches = [];
    private readonly HashSet<string> importedReferences = new(StringComparer.OrdinalIgnoreCase);
    private long lastBatchId;

    public Task<InvoiceImportResult> ImportAsync(IReadOnlyList<InvoiceIntakeRow> rows, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        var validationIssues = InvoiceIntakeCsv.ValidateRows(rows);
        if (validationIssues.Count != 0)
            return Task.FromResult(new InvoiceImportResult(null, validationIssues));

        lock (gate)
        {
            var existing = new HashSet<string>(importedReferences, StringComparer.OrdinalIgnoreCase);
            existing.UnionWith(invoices.Values.Select(invoice => invoice.Reference));
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var issues = new List<InvoiceIntakeIssue>();
            var orderedRows = rows.OrderBy(row => row.Row).ToArray();
            foreach (var row in orderedRows)
            {
                if (!seen.Add(row.InvoiceReference))
                    issues.Add(new(row.Row, $"Invoice reference {row.InvoiceReference} appears more than once in this file."));
                if (existing.Contains(row.InvoiceReference))
                    issues.Add(new(row.Row, $"Invoice reference {row.InvoiceReference} already exists."));
                if (!purchaseOrders.ContainsKey(row.PurchaseOrderReference))
                    issues.Add(new(row.Row, $"Purchase order {row.PurchaseOrderReference} was not found."));
            }

            if (issues.Count != 0)
                return Task.FromResult(new InvoiceImportResult(null, issues));

            ct.ThrowIfCancellationRequested();
            var lastInvoiceId = invoices.Keys.Max();
            var lines = new List<InvoiceIntakeLine>(orderedRows.Length);
            var exceptionCount = 0;
            foreach (var row in orderedRows)
            {
                var reference = row.InvoiceReference.ToUpperInvariant();
                var order = purchaseOrders[row.PurchaseOrderReference];
                long? exceptionId = null;
                if (row.Amount != order.Amount)
                {
                    exceptionId = ++lastInvoiceId;
                    invoices.Add(exceptionId.Value, new Invoice(exceptionId.Value, reference, order.Supplier,
                        row.Amount, order.Amount, ReviewStatus.Open, BitConverter.GetBytes(++versionCounter)));
                    exceptionCount++;
                }
                importedReferences.Add(reference);
                lines.Add(new(reference, order.Reference, order.Supplier, row.Amount, order.Amount, exceptionId));
            }

            var batch = new InvoiceIntakeBatch(++lastBatchId, DateTimeOffset.UtcNow, lines.Count - exceptionCount, exceptionCount);
            intakeBatches.Add(batch.Id, new(batch, lines.AsReadOnly()));
            return Task.FromResult(new InvoiceImportResult(batch.Id, []));
        }
    }

    public Task<IReadOnlyList<InvoiceIntakeBatch>> ListBatchesAsync(long? before, int limit, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        lock (gate)
        {
            IReadOnlyList<InvoiceIntakeBatch> result = intakeBatches.Values.Select(details => details.Batch)
                .Where(batch => before is null || batch.Id < before).OrderByDescending(batch => batch.Id).Take(limit).ToArray();
            return Task.FromResult(result);
        }
    }

    public Task<InvoiceIntakeDetails?> FindBatchAsync(long id, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        lock (gate)
            return Task.FromResult(intakeBatches.GetValueOrDefault(id));
    }
}
