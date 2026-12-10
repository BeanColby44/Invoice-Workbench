namespace InvoiceWorkbench;

public enum ReviewStatus : byte { Open = 0, Held = 1, Cleared = 2 }
public enum ReviewResult : byte { Saved = 0, Missing = 1, Conflict = 2, InvalidTransition = 3 }

public sealed record Invoice(long Id, string Reference, string Supplier, decimal InvoiceAmount,
    decimal OrderAmount, ReviewStatus Status, byte[] Version)
{
    public decimal Variance => InvoiceAmount - OrderAmount;
}

public sealed record ReviewEntry(ReviewStatus PreviousStatus, ReviewStatus NewStatus, string Note,
    DateTimeOffset ReviewedAtUtc);

public sealed record InvoiceDetail(Invoice Invoice, IReadOnlyList<ReviewEntry> History);

public interface IInvoiceStore
{
    Task<IReadOnlyList<Invoice>> ListAsync(ReviewStatus? status, long? before, string? referencePrefix, int limit,
        CancellationToken ct);
    Task<InvoiceDetail?> FindAsync(long id, CancellationToken ct);
    Task<ReviewResult> ReviewAsync(long id, byte[] version, ReviewStatus status, string note, CancellationToken ct);
}

public sealed partial class DemoInvoiceStore : IInvoiceStore
{
    private static readonly string[] Suppliers =
        ["Cedar Office Supply", "Harbor Freight Services", "Marlowe Packaging", "Aster Facilities"];

    private readonly object gate = new();
    private readonly Dictionary<long, Invoice> invoices = Enumerable.Range(1, 42).ToDictionary(
        number => (long)number,
        number => new Invoice(number, $"INV-{10400 + number}", Suppliers[number % Suppliers.Length],
            295m + number * 27.45m, 290m + number * 25m,
            number % 7 == 0 ? ReviewStatus.Cleared : number % 5 == 0 ? ReviewStatus.Held : ReviewStatus.Open,
            BitConverter.GetBytes((long)number)));
    private readonly Dictionary<long, List<ReviewEntry>> history = [];
    private long versionCounter = 42;

    public Task<IReadOnlyList<Invoice>> ListAsync(ReviewStatus? status, long? before, string? referencePrefix,
        int limit, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        lock (gate)
        {
            IReadOnlyList<Invoice> result = invoices.Values
                .Where(invoice => (status is null || invoice.Status == status) &&
                                  (before is null || invoice.Id < before) &&
                                  (referencePrefix is null || invoice.Reference.StartsWith(referencePrefix,
                                      StringComparison.OrdinalIgnoreCase)))
                .OrderByDescending(invoice => invoice.Id).Take(limit).ToArray();
            return Task.FromResult(result);
        }
    }

    public Task<InvoiceDetail?> FindAsync(long id, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        lock (gate)
        {
            if (!invoices.TryGetValue(id, out var invoice))
                return Task.FromResult<InvoiceDetail?>(null);

            ReviewEntry[] recentFirst = history.TryGetValue(id, out var entries)
                ? Enumerable.Reverse(entries).ToArray()
                : [];
            return Task.FromResult<InvoiceDetail?>(new InvoiceDetail(invoice, recentFirst));
        }
    }

    public Task<ReviewResult> ReviewAsync(long id, byte[] version, ReviewStatus status, string note, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        lock (gate)
        {
            if (!invoices.TryGetValue(id, out var invoice))
                return Task.FromResult(ReviewResult.Missing);
            if (!invoice.Version.AsSpan().SequenceEqual(version))
                return Task.FromResult(ReviewResult.Conflict);
            if (invoice.Status == ReviewStatus.Cleared || invoice.Status == status ||
                status is not (ReviewStatus.Held or ReviewStatus.Cleared) || string.IsNullOrWhiteSpace(note) || note.Length > 400)
                return Task.FromResult(ReviewResult.InvalidTransition);

            var updated = invoice with { Status = status, Version = BitConverter.GetBytes(++versionCounter) };
            if (!history.TryGetValue(id, out var entries))
                history[id] = entries = [];
            entries.Add(new ReviewEntry(invoice.Status, status, note, DateTimeOffset.UtcNow));
            invoices[id] = updated;
            return Task.FromResult(ReviewResult.Saved);
        }
    }
}
