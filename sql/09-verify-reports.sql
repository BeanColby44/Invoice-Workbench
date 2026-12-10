SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @Supplier nvarchar(120) = N'Report verification c831 %_';
    INSERT finance.InvoiceException (InvoiceReference, SupplierName, InvoiceAmount, OrderAmount, Status)
    VALUES (N'IT-RPT-OPEN', @Supplier, 125.00, 100.00, 0),
           (N'IT-RPT-HELD', @Supplier, 70.00, 100.00, 1),
           (N'IT-RPT-CLEARED', @Supplier, 115.00, 100.00, 2);

    DECLARE @Report TABLE
    (
        Status tinyint NULL, Supplier nvarchar(120) NULL, ExceptionCount bigint,
        InvoiceTotal decimal(38,2), OrderTotal decimal(38,2), NetVariance decimal(38,2)
    );
    INSERT @Report EXEC finance.GetInvoiceReport @Supplier = N'REPORT VERIFICATION C831 %_';
    IF (SELECT COUNT(*) FROM @Report) <> 4
        OR NOT EXISTS (SELECT 1 FROM @Report WHERE Status = 0 AND ExceptionCount = 1 AND NetVariance = 25.00)
        OR NOT EXISTS (SELECT 1 FROM @Report WHERE Status = 1 AND ExceptionCount = 1 AND NetVariance = -30.00)
        OR NOT EXISTS (SELECT 1 FROM @Report WHERE Status = 2 AND ExceptionCount = 1 AND NetVariance = 15.00)
        OR NOT EXISTS (SELECT 1 FROM @Report WHERE Supplier = @Supplier AND ExceptionCount = 3
            AND InvoiceTotal = 310.00 AND OrderTotal = 300.00 AND NetVariance = 10.00)
        THROW 51040, 'Report totals and literal supplier filter did not match the queue.', 1;

    DECLARE @Id bigint, @Version binary(8), @Result tinyint;
    SELECT @Id = Id, @Version = Version FROM finance.InvoiceException WHERE InvoiceReference = N'IT-RPT-OPEN';
    EXEC finance.ReviewInvoiceException @Id = @Id, @ExpectedVersion = @Version, @NewStatus = 1,
        @Note = N'Verify that a review updates current report totals.', @Result = @Result OUTPUT;
    IF @Result <> 0 THROW 51041, 'The report verification review did not save.', 1;

    DELETE @Report;
    INSERT @Report EXEC finance.GetInvoiceReport @Status = 1, @Supplier = @Supplier, @Limit = 1;
    IF (SELECT COUNT(*) FROM @Report) <> 2
        OR NOT EXISTS (SELECT 1 FROM @Report WHERE Status = 1 AND ExceptionCount = 2 AND NetVariance = -5.00)
        OR NOT EXISTS (SELECT 1 FROM @Report WHERE Supplier = @Supplier AND ExceptionCount = 2 AND NetVariance = -5.00)
        THROW 51042, 'The report did not reflect the accepted review.', 1;

    DECLARE @Export TABLE
    (
        InvoiceReference nvarchar(30), SupplierName nvarchar(120), InvoiceAmount decimal(19,2),
        OrderAmount decimal(19,2), Status tinyint
    );
    INSERT @Export EXEC finance.ExportInvoiceReport @Status = 1, @Supplier = @Supplier;
    IF (SELECT COUNT(*) FROM @Export) <> 2
        OR NOT EXISTS (SELECT 1 FROM @Export WHERE InvoiceReference = N'IT-RPT-OPEN' AND Status = 1)
        OR NOT EXISTS (SELECT 1 FROM @Export WHERE InvoiceReference = N'IT-RPT-HELD' AND Status = 1)
        THROW 51043, 'The export did not include the expected current exceptions.', 1;

    DELETE @Export;
    INSERT @Export EXEC finance.ExportInvoiceReport @Status = 1, @Supplier = @Supplier, @Limit = 1;
    IF (SELECT COUNT(*) FROM @Export) <> 1
        OR NOT EXISTS (SELECT 1 FROM @Export WHERE InvoiceReference = N'IT-RPT-HELD')
        THROW 51044, 'The export row limit or newest-first ordering failed.', 1;

    ROLLBACK TRANSACTION;
    PRINT 'Invoice report and export verification passed.';
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO
