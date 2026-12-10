CREATE OR ALTER PROCEDURE finance.GetInvoiceReport
    @Status tinyint = NULL,
    @Supplier nvarchar(120) = NULL,
    @Limit int = 51
AS
BEGIN
    SET NOCOUNT ON;
    IF @Limit IS NULL OR @Limit NOT BETWEEN 1 AND 51 OR @Status NOT IN (0,1,2)
        THROW 50011, 'Invalid report parameters.', 1;

    WITH Filtered AS
    (
        SELECT Status, SupplierName COLLATE Latin1_General_100_CI_AS_SC AS Supplier, InvoiceAmount, OrderAmount
        FROM finance.InvoiceException
        WHERE (@Status IS NULL OR Status = @Status)
            AND (@Supplier IS NULL OR CHARINDEX(@Supplier, SupplierName COLLATE Latin1_General_100_CI_AS_SC) > 0)
    ), Totals AS
    (
        SELECT Status, Supplier, GROUPING(Status) AS IsSupplier, COUNT_BIG(*) AS ExceptionCount,
            SUM(InvoiceAmount) AS InvoiceTotal, SUM(OrderAmount) AS OrderTotal,
            SUM(InvoiceAmount - OrderAmount) AS NetVariance
        FROM Filtered
        GROUP BY GROUPING SETS ((Status), (Supplier))
    ), Ranked AS
    (
        SELECT Status, Supplier, IsSupplier, ExceptionCount, InvoiceTotal, OrderTotal, NetVariance,
            ROW_NUMBER() OVER (PARTITION BY IsSupplier ORDER BY ABS(NetVariance) DESC, Supplier, Status) AS ReportPosition
        FROM Totals
    )
    SELECT Status, Supplier, ExceptionCount, InvoiceTotal, OrderTotal, NetVariance
    FROM Ranked
    WHERE IsSupplier = 0 OR ReportPosition <= @Limit
    ORDER BY IsSupplier, ReportPosition OPTION (RECOMPILE);
END;
GO

CREATE OR ALTER PROCEDURE finance.ExportInvoiceReport
    @Status tinyint = NULL,
    @Supplier nvarchar(120) = NULL,
    @Limit int = 1001
AS
BEGIN
    SET NOCOUNT ON;
    IF @Limit IS NULL OR @Limit NOT BETWEEN 1 AND 1001 OR @Status NOT IN (0,1,2)
        THROW 50012, 'Invalid export parameters.', 1;

    SELECT TOP (@Limit) InvoiceReference, SupplierName, InvoiceAmount, OrderAmount, Status
    FROM finance.InvoiceException
    WHERE (@Status IS NULL OR Status = @Status)
        AND (@Supplier IS NULL OR CHARINDEX(@Supplier, SupplierName COLLATE Latin1_General_100_CI_AS_SC) > 0)
    ORDER BY Id DESC OPTION (RECOMPILE);
END;
GO

GRANT EXECUTE ON OBJECT::finance.GetInvoiceReport TO invoice_workbench;
GRANT EXECUTE ON OBJECT::finance.ExportInvoiceReport TO invoice_workbench;
GO
