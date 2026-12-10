using Microsoft.AspNetCore.Mvc.RazorPages;

namespace InvoiceWorkbench.Pages;

public sealed class OrdersModel(IPurchaseOrderStore store) : PageModel
{
    public IReadOnlyList<PurchaseOrder> Orders { get; private set; } = [];

    public async Task OnGetAsync(CancellationToken ct)
    {
        Orders = await store.ListPurchaseOrdersAsync(ct);
    }
}
