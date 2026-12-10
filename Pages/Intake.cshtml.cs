using System.Globalization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace InvoiceWorkbench.Pages;

[RequestSizeLimit(256 * 1024)]
[RequestFormLimits(MultipartBodyLengthLimit = 256 * 1024)]
public sealed class IntakeModel(IInvoiceIntakeStore store) : PageModel
{
    private const int PageSize = 10;
    private const string ImportedBatchKey = "RecentlyImportedInvoiceBatch";

    [BindProperty]
    public IntakeInput Input { get; set; } = new();

    public IReadOnlyList<InvoiceIntakeIssue> Issues { get; private set; } = [];
    public IReadOnlyList<InvoiceIntakeBatch> Batches { get; private set; } = [];
    public InvoiceIntakeDetails? SelectedBatch { get; private set; }
    public long? NextCursor { get; private set; }
    public bool HasCursor { get; private set; }
    public bool IsNewBatch { get; private set; }

    public async Task<IActionResult> OnGetAsync(long? batchId, long? before, CancellationToken ct)
    {
        if (!ModelState.IsValid || batchId is <= 0 || before is <= 0)
            return BadRequest();

        if (batchId is long id)
        {
            SelectedBatch = await store.FindBatchAsync(id, ct);
            if (SelectedBatch is null)
                return NotFound();
            IsNewBatch = TempData[ImportedBatchKey] as string == id.ToString(CultureInfo.InvariantCulture);
        }

        await LoadBatchesAsync(before, ct);
        return Page();
    }

    public async Task<IActionResult> OnPostAsync(CancellationToken ct)
    {
        var (rows, issues) = await InvoiceIntakeCsv.ReadAsync(Input.File, ct);
        if (issues.Count == 0)
        {
            var result = await store.ImportAsync(rows, ct);
            if (result.BatchId is long batchId)
            {
                TempData[ImportedBatchKey] = batchId.ToString(CultureInfo.InvariantCulture);
                return RedirectToPage(new { batchId });
            }
            Issues = result.Issues;
        }
        else
        {
            Issues = issues;
        }

        Response.StatusCode = StatusCodes.Status400BadRequest;
        await LoadBatchesAsync(null, ct);
        return Page();
    }

    private async Task LoadBatchesAsync(long? before, CancellationToken ct)
    {
        HasCursor = before.HasValue;
        var batches = await store.ListBatchesAsync(before, PageSize + 1, ct);
        Batches = batches.Take(PageSize).ToArray();
        NextCursor = batches.Count > PageSize ? Batches[^1].Id : null;
    }

    public sealed class IntakeInput
    {
        public IFormFile? File { get; set; }
    }
}
