-- Apply after 01-schema.sql and 02-procedures.sql.
SET XACT_ABORT ON;
GO

CREATE TABLE finance.PurchaseOrder
(
    PurchaseOrderReference nvarchar(30) NOT NULL CONSTRAINT PK_PurchaseOrder PRIMARY KEY,
    SupplierName nvarchar(120) NOT NULL,
    OrderAmount decimal(19,2) NOT NULL CONSTRAINT CK_PurchaseOrderAmount CHECK (OrderAmount >= 0)
);

INSERT finance.PurchaseOrder (PurchaseOrderReference, SupplierName, OrderAmount)
VALUES (N'PO-1001', N'Cedar Office Supply', 125.00),
       (N'PO-1002', N'Harbor Freight Services', 180.00),
       (N'PO-1003', N'Marlowe Packaging', 240.00),
       (N'PO-1004', N'Aster Facilities', 95.00);

CREATE TABLE finance.InvoiceImportBatch
(
    Id bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_InvoiceImportBatch PRIMARY KEY,
    ImportedAtUtc datetime2(3) NOT NULL CONSTRAINT DF_InvoiceImportTime DEFAULT SYSUTCDATETIME(),
    MatchedCount int NOT NULL,
    ExceptionCount int NOT NULL,
    CONSTRAINT CK_InvoiceImportCounts CHECK (
        MatchedCount >= 0 AND ExceptionCount >= 0 AND MatchedCount + ExceptionCount BETWEEN 1 AND 200
    )
);

CREATE TABLE finance.InvoiceImportLine
(
    BatchId bigint NOT NULL CONSTRAINT FK_InvoiceImportLine_Batch REFERENCES finance.InvoiceImportBatch(Id),
    RowNumber int NOT NULL,
    InvoiceReference nvarchar(30) NOT NULL CONSTRAINT UQ_InvoiceImportLine_InvoiceReference UNIQUE,
    PurchaseOrderReference nvarchar(30) NOT NULL CONSTRAINT FK_InvoiceImportLine_Order
        REFERENCES finance.PurchaseOrder(PurchaseOrderReference),
    SupplierName nvarchar(120) NOT NULL,
    InvoiceAmount decimal(19,2) NOT NULL,
    OrderAmount decimal(19,2) NOT NULL,
    ExceptionId bigint NULL CONSTRAINT FK_InvoiceImportLine_Exception REFERENCES finance.InvoiceException(Id),
    CONSTRAINT PK_InvoiceImportLine PRIMARY KEY (BatchId, RowNumber),
    CONSTRAINT CK_InvoiceImportLineOutcome CHECK (
        InvoiceAmount >= 0 AND OrderAmount >= 0 AND
        ((InvoiceAmount = OrderAmount AND ExceptionId IS NULL) OR (InvoiceAmount <> OrderAmount AND ExceptionId IS NOT NULL))
    )
);
GO

CREATE TYPE finance.InvoiceIntakeRows AS TABLE
(
    RowNumber int NOT NULL PRIMARY KEY,
    InvoiceReference nvarchar(30) NOT NULL,
    PurchaseOrderReference nvarchar(30) NOT NULL,
    InvoiceAmount decimal(19,2) NOT NULL
);
GO

CREATE OR ALTER PROCEDURE finance.ImportInvoices
    @Rows finance.InvoiceIntakeRows READONLY,
    @BatchId bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @BatchId = NULL;

    DECLARE @Issues table (RowNumber int NULL, ErrorCode tinyint NOT NULL);
    DECLARE @RowCount int = (SELECT COUNT(*) FROM @Rows);
    IF @RowCount NOT BETWEEN 1 AND 200
        INSERT @Issues VALUES (NULL, 4);
    ELSE
        INSERT @Issues
        SELECT RowNumber, 4 FROM @Rows
        WHERE RowNumber NOT BETWEEN 2 AND 201 OR InvoiceAmount < 0
            OR DATALENGTH(InvoiceReference) = 0 OR DATALENGTH(PurchaseOrderReference) = 0
            OR InvoiceReference COLLATE Latin1_General_100_BIN2 LIKE N'%[^0-9A-Z_.-]%'
            OR PurchaseOrderReference COLLATE Latin1_General_100_BIN2 LIKE N'%[^0-9A-Z_.-]%';

    IF EXISTS (SELECT 1 FROM @Issues)
    BEGIN
        SELECT RowNumber, ErrorCode FROM @Issues ORDER BY RowNumber, ErrorCode;
        RETURN;
    END;

    BEGIN TRY
        BEGIN TRANSACTION;

        -- Serialize competing imports so a retry gets row errors instead of a unique-key exception.
        DECLARE @LockResult int;
        EXEC @LockResult = sys.sp_getapplock @Resource = N'finance.invoice-intake', @LockMode = 'Exclusive',
            @LockOwner = 'Transaction', @LockTimeout = 10000;
        IF @LockResult < 0
        BEGIN
            COMMIT TRANSACTION;
            SELECT CONVERT(int, NULL) AS RowNumber, CONVERT(tinyint, 5) AS ErrorCode;
            RETURN;
        END;

        WITH RankedRows AS
        (
            SELECT RowNumber, ROW_NUMBER() OVER (PARTITION BY InvoiceReference ORDER BY RowNumber) AS Sequence
            FROM @Rows
        )
        INSERT @Issues SELECT RowNumber, 1 FROM RankedRows WHERE Sequence > 1;

        INSERT @Issues
        SELECT input.RowNumber, 2 FROM @Rows AS input
        WHERE EXISTS (SELECT 1 FROM finance.InvoiceImportLine WHERE InvoiceReference = input.InvoiceReference)
           OR EXISTS (SELECT 1 FROM finance.InvoiceException WITH (UPDLOCK, HOLDLOCK) WHERE InvoiceReference = input.InvoiceReference);

        DECLARE @Orders table (RowNumber int PRIMARY KEY, SupplierName nvarchar(120), OrderAmount decimal(19,2));
        INSERT @Orders
        SELECT input.RowNumber, purchase.SupplierName, purchase.OrderAmount
        FROM @Rows AS input
        JOIN finance.PurchaseOrder AS purchase WITH (HOLDLOCK) ON purchase.PurchaseOrderReference = input.PurchaseOrderReference;

        INSERT @Issues
        SELECT input.RowNumber, 3 FROM @Rows AS input
        WHERE NOT EXISTS (SELECT 1 FROM @Orders WHERE RowNumber = input.RowNumber);

        IF NOT EXISTS (SELECT 1 FROM @Issues)
        BEGIN
            DECLARE @Exceptions table (InvoiceReference nvarchar(30) PRIMARY KEY, Id bigint);
            INSERT finance.InvoiceException (InvoiceReference, SupplierName, InvoiceAmount, OrderAmount)
            OUTPUT inserted.InvoiceReference, inserted.Id INTO @Exceptions
            SELECT input.InvoiceReference, purchase.SupplierName, input.InvoiceAmount, purchase.OrderAmount
            FROM @Rows AS input JOIN @Orders AS purchase ON purchase.RowNumber = input.RowNumber
            WHERE input.InvoiceAmount <> purchase.OrderAmount;

            DECLARE @ExceptionCount int = @@ROWCOUNT;
            INSERT finance.InvoiceImportBatch (MatchedCount, ExceptionCount)
            VALUES (@RowCount - @ExceptionCount, @ExceptionCount);
            SET @BatchId = CONVERT(bigint, SCOPE_IDENTITY());

            INSERT finance.InvoiceImportLine
                (BatchId, RowNumber, InvoiceReference, PurchaseOrderReference, SupplierName, InvoiceAmount, OrderAmount, ExceptionId)
            SELECT @BatchId, input.RowNumber, input.InvoiceReference, input.PurchaseOrderReference,
                purchase.SupplierName, input.InvoiceAmount, purchase.OrderAmount, exception.Id
            FROM @Rows AS input JOIN @Orders AS purchase ON purchase.RowNumber = input.RowNumber
            LEFT JOIN @Exceptions AS exception ON exception.InvoiceReference = input.InvoiceReference;
        END;

        COMMIT TRANSACTION;
        SELECT RowNumber, ErrorCode FROM @Issues ORDER BY RowNumber, ErrorCode;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE finance.ListInvoiceIntakeBatches
    @BeforeId bigint = NULL,
    @Limit int = 11
AS
BEGIN
    SET NOCOUNT ON;
    IF @Limit IS NULL OR @Limit NOT BETWEEN 1 AND 101 OR @BeforeId < 1
        THROW 50006, 'Invalid batch history parameters.', 1;

    SELECT TOP (@Limit) Id, ImportedAtUtc, MatchedCount, ExceptionCount
    FROM finance.InvoiceImportBatch
    WHERE @BeforeId IS NULL OR Id < @BeforeId
    ORDER BY Id DESC OPTION (RECOMPILE);
END;
GO

CREATE OR ALTER PROCEDURE finance.GetInvoiceIntakeBatch @Id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SELECT batch.Id, batch.ImportedAtUtc, batch.MatchedCount, batch.ExceptionCount,
        line.InvoiceReference, line.PurchaseOrderReference, line.SupplierName, line.InvoiceAmount, line.OrderAmount, line.ExceptionId
    FROM finance.InvoiceImportBatch AS batch
    JOIN finance.InvoiceImportLine AS line ON line.BatchId = batch.Id
    WHERE batch.Id = @Id
    ORDER BY line.RowNumber;
END;
GO

GRANT EXECUTE, REFERENCES ON TYPE::finance.InvoiceIntakeRows TO invoice_workbench;
GRANT EXECUTE ON OBJECT::finance.ImportInvoices TO invoice_workbench;
GRANT EXECUTE ON OBJECT::finance.ListInvoiceIntakeBatches TO invoice_workbench;
GRANT EXECUTE ON OBJECT::finance.GetInvoiceIntakeBatch TO invoice_workbench;
GO
