using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace InvoiceWorkbench.Pages;

public sealed class IndexModel(IInvoiceStore store) : PageModel
{
    private const int PageSize = 15;
    public IReadOnlyList<Invoice> Invoices { get; private set; } = [];
    public ReviewStatus? Status { get; private set; }
    public string? ReferencePrefix { get; private set; }
    public bool HasCursor { get; private set; }
    public long? NextCursor { get; private set; }

    public async Task<IActionResult> OnGetAsync(ReviewStatus? status, long? before, string? reference, CancellationToken ct)
    {
        if (!ModelState.IsValid || (status.HasValue && !Enum.IsDefined(status.Value)) || before is <= 0 || reference?.Length > 30)
            return BadRequest("Invalid queue filter.");

        Status = status;
        ReferencePrefix = string.IsNullOrWhiteSpace(reference) ? null : reference.Trim();
        HasCursor = before.HasValue;
        var invoices = await store.ListAsync(status, before, ReferencePrefix, PageSize + 1, ct);
        Invoices = invoices.Take(PageSize).ToArray();
        if (invoices.Count > PageSize)
            NextCursor = Invoices[^1].Id;
        return Page();
    }
}
