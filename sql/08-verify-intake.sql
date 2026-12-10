-- Run after 03-seed.sql and 06-intake.sql. Any changes are rolled back.
SET NOCOUNT ON;
SET XACT_ABORT ON;
BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @ExistingReference nvarchar(30) = (SELECT TOP (1) InvoiceReference FROM finance.InvoiceException ORDER BY Id);
    IF @ExistingReference IS NULL THROW 50130, 'Seed an existing exception first.', 1;

    DECLARE @Rows finance.InvoiceIntakeRows;
    DECLARE @Issues table (RowNumber int NULL, ErrorCode tinyint NOT NULL);
    DECLARE @BatchId bigint, @SavedBatchId bigint, @BatchCount int = (SELECT COUNT(*) FROM finance.InvoiceImportBatch);
    INSERT @Rows VALUES (2, N'INTAKE-VERIFY-MATCH', N'PO-1001', 125.00), (3, N'INTAKE-VERIFY-VARIANCE', N'PO-1002', 185.00);
    INSERT @Issues EXEC finance.ImportInvoices @Rows, @BatchId OUTPUT;

    IF @BatchId IS NULL OR EXISTS (SELECT 1 FROM @Issues) OR NOT EXISTS (
        SELECT 1 FROM finance.InvoiceImportBatch WHERE Id = @BatchId AND MatchedCount = 1 AND ExceptionCount = 1
    ) THROW 50131, 'A valid mixed batch did not import.', 1;

    SET @SavedBatchId = @BatchId;
    IF EXISTS (SELECT 1 FROM finance.InvoiceException WHERE InvoiceReference = N'INTAKE-VERIFY-MATCH') OR NOT EXISTS (
        SELECT 1 FROM finance.InvoiceImportLine
        WHERE BatchId = @BatchId AND InvoiceReference = N'INTAKE-VERIFY-MATCH' AND ExceptionId IS NULL
    ) THROW 50132, 'An exact match was not recorded correctly.', 1;

    IF NOT EXISTS (
        SELECT 1 FROM finance.InvoiceImportLine AS line
        JOIN finance.InvoiceException AS exception ON exception.Id = line.ExceptionId
        WHERE line.BatchId = @BatchId AND line.InvoiceReference = N'INTAKE-VERIFY-VARIANCE'
            AND exception.InvoiceReference = line.InvoiceReference AND exception.SupplierName = N'Harbor Freight Services'
            AND exception.Status = 0 AND exception.InvoiceAmount = 185.00 AND exception.OrderAmount = 180.00
    ) THROW 50133, 'An amount variance did not reach the open exception queue.', 1;

    DELETE FROM @Rows;
    INSERT @Rows VALUES
        (2, N'INTAKE-VERIFY-ROLLBACK', N'PO-1001', 130.00),
        (3, N'INTAKE-VERIFY-MATCH', N'PO-1001', 125.00),
        (4, @ExistingReference, N'PO-1001', 125.00),
        (5, N'INTAKE-VERIFY-UNKNOWN', N'PO-9999', 125.00),
        (6, N'INTAKE-VERIFY-ROLLBACK', N'PO-1001', 130.00);
    INSERT @Issues EXEC finance.ImportInvoices @Rows, @BatchId OUTPUT;

    IF @BatchId IS NOT NULL OR (SELECT COUNT(*) FROM @Issues) <> 4
        OR NOT EXISTS (SELECT 1 FROM @Issues WHERE RowNumber = 3 AND ErrorCode = 2)
        OR NOT EXISTS (SELECT 1 FROM @Issues WHERE RowNumber = 4 AND ErrorCode = 2)
        OR NOT EXISTS (SELECT 1 FROM @Issues WHERE RowNumber = 5 AND ErrorCode = 3)
        OR NOT EXISTS (SELECT 1 FROM @Issues WHERE RowNumber = 6 AND ErrorCode = 1)
        THROW 50134, 'A rejected batch did not return the expected issues.', 1;

    IF (SELECT COUNT(*) FROM finance.InvoiceImportBatch) <> @BatchCount + 1
        OR EXISTS (SELECT 1 FROM finance.InvoiceException WHERE InvoiceReference = N'INTAKE-VERIFY-ROLLBACK')
        OR EXISTS (SELECT 1 FROM finance.InvoiceImportLine WHERE InvoiceReference = N'INTAKE-VERIFY-ROLLBACK')
        THROW 50135, 'A rejected batch wrote partial results.', 1;

    DECLARE @Details table (
        Id bigint, ImportedAtUtc datetime2(3), MatchedCount int, ExceptionCount int, InvoiceReference nvarchar(30),
        PurchaseOrderReference nvarchar(30), SupplierName nvarchar(120), InvoiceAmount decimal(19,2),
        OrderAmount decimal(19,2), ExceptionId bigint
    );
    INSERT @Details EXEC finance.GetInvoiceIntakeBatch @SavedBatchId;
    IF (SELECT COUNT(*) FROM @Details WHERE Id = @SavedBatchId AND MatchedCount = 1 AND ExceptionCount = 1) <> 2
        THROW 50136, 'The saved batch did not return both invoice results.', 1;

    ROLLBACK TRANSACTION;
    PRINT 'Invoice intake checks passed.';
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO
