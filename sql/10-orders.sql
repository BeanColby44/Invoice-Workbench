CREATE OR ALTER PROCEDURE finance.ListPurchaseOrders
AS
BEGIN
    SET NOCOUNT ON;
    SELECT PurchaseOrderReference, SupplierName, OrderAmount
    FROM finance.PurchaseOrder
    ORDER BY PurchaseOrderReference;
END;
GO
GRANT EXECUTE ON OBJECT::finance.ListPurchaseOrders TO invoice_workbench;
GO
