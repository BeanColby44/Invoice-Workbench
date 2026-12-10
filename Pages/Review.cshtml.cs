using System.ComponentModel.DataAnnotations;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace InvoiceWorkbench.Pages;

public sealed class ReviewModel(IInvoiceStore store) : PageModel
{
    public InvoiceDetail Detail { get; private set; } = null!;
    public Invoice Invoice => Detail.Invoice;
    [BindProperty] public ReviewInput Input { get; set; } = new();
    [TempData] public string? Message { get; set; }
    public bool ReloadRequired { get; private set; }

    public sealed class ReviewInput
    {
        [Required] public string? Version { get; set; }
        [Required(ErrorMessage = "Choose a review decision.")]
        public ReviewStatus? Decision { get; set; }
        [Display(Name = "Review note")]
        [Required(ErrorMessage = "Enter a review note.")]
        [StringLength(400, ErrorMessage = "Use 400 characters or fewer.")]
        public string? Note { get; set; }
    }

    public async Task<IActionResult> OnGetAsync(long id, CancellationToken ct)
    {
        var detail = await store.FindAsync(id, ct);
        if (detail is null)
            return NotFound();

        Detail = detail;
        Input.Version = Convert.ToBase64String(Invoice.Version);
        return Page();
    }

    public async Task<IActionResult> OnPostAsync(long id, CancellationToken ct)
    {
        var detail = await store.FindAsync(id, ct);
        if (detail is null)
            return NotFound();
        Detail = detail;

        var version = new byte[8];
        if (Input.Version is null ||
            !Convert.TryFromBase64String(Input.Version, version, out var written) || written != version.Length)
        {
            ReloadRequired = true;
            ModelState.AddModelError(string.Empty, "The review version is unavailable. Reload the invoice before continuing.");
            return Page();
        }

        if (!ModelState.IsValid)
            return Page();

        var result = await store.ReviewAsync(id, version, Input.Decision!.Value, Input.Note!.Trim(), ct);
        switch (result)
        {
            case ReviewResult.Saved:
                Message = "Review saved.";
                return RedirectToPage(new { id });
            case ReviewResult.Missing:
                return NotFound();
            case ReviewResult.Conflict:
                Response.StatusCode = StatusCodes.Status409Conflict;
                Detail = await store.FindAsync(id, ct) ?? Detail;
                ReloadRequired = true;
                ModelState.AddModelError(string.Empty,
                    "Another review changed this invoice. Copy your note if needed, then reload the invoice.");
                return Page();
            case ReviewResult.InvalidTransition:
                ModelState.AddModelError("Input.Decision", "Choose a decision available for the current status.");
                return Page();
            default:
                throw new InvalidOperationException($"Unexpected review result {result}.");
        }
    }
}
