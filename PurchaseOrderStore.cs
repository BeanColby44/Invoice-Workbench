namespace InvoiceWorkbench;

public interface IPurchaseOrderStore
{
    Task<IReadOnlyList<PurchaseOrder>> ListPurchaseOrdersAsync(CancellationToken ct);
}

public sealed partial class DemoInvoiceStore : IPurchaseOrderStore
{
    public Task<IReadOnlyList<PurchaseOrder>> ListPurchaseOrdersAsync(CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        IReadOnlyList<PurchaseOrder> orders = purchaseOrders.Values.OrderBy(order => order.Reference).ToArray();
        return Task.FromResult(orders);
    }
}

public sealed partial class SqlInvoiceStore : IPurchaseOrderStore
{
    public async Task<IReadOnlyList<PurchaseOrder>> ListPurchaseOrdersAsync(CancellationToken ct)
    {
        await using var connection = new Microsoft.Data.SqlClient.SqlConnection(connectionString);
        using var command = Procedure(connection, "finance.ListPurchaseOrders");
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);
        var orders = new List<PurchaseOrder>();
        while (await reader.ReadAsync(ct))
            orders.Add(new PurchaseOrder(reader.GetString(0), reader.GetString(1), reader.GetDecimal(2)));
        return orders;
    }
}
