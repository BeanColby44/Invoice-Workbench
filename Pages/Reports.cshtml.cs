using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace InvoiceWorkbench.Pages;

[ResponseCache(Location = ResponseCacheLocation.None, NoStore = true)]
public sealed class ReportsModel(IInvoiceReportStore reports) : PageModel
{
    public InvoiceReport Report { get; private set; } = null!;
    public ReviewStatus? Status { get; private set; }
    public string? Supplier { get; private set; }

    public async Task<IActionResult> OnGetAsync(ReviewStatus? status, string? supplier, CancellationToken ct)
    {
        if (!TryGetFilter(status, supplier, out var filter))
            return BadRequest("Invalid report filter.");

        Report = await reports.GetReportAsync(filter, ct);
        return Page();
    }

    public async Task<IActionResult> OnGetExportAsync(ReviewStatus? status, string? supplier, CancellationToken ct)
    {
        if (!TryGetFilter(status, supplier, out var filter))
            return BadRequest("Invalid report filter.");

        var rows = await reports.ListExportRowsAsync(filter, ct);
        if (rows.Count > InvoiceReport.ExportLimit)
            return StatusCode(StatusCodes.Status422UnprocessableEntity, "Narrow the report filters before exporting these exceptions.");

        return File(InvoiceReportCsv.Encode(rows), "text/csv; charset=utf-8", "invoice-exceptions.csv");
    }

    private bool TryGetFilter(ReviewStatus? status, string? supplier, out InvoiceReportFilter filter)
    {
        Status = status;
        Supplier = string.IsNullOrWhiteSpace(supplier) ? null : supplier.Trim();
        filter = new InvoiceReportFilter(Status, Supplier);
        return ModelState.IsValid && (!Status.HasValue || Enum.IsDefined(Status.Value)) &&
            (Supplier is null || Supplier.Length <= InvoiceReportFilter.SupplierNameLimit);
    }
}
