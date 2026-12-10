CREATE OR ALTER PROCEDURE finance.ListInvoiceExceptions
    @Status tinyint = NULL,
    @BeforeId bigint = NULL,
    @Limit int = 16,
    @ReferencePrefix nvarchar(30) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @Limit IS NULL OR @Limit NOT BETWEEN 1 AND 101 OR @BeforeId < 1 OR @Status NOT IN (0,1,2)
        THROW 50001, 'Invalid queue parameters.', 1;

    DECLARE @ReferencePattern nvarchar(61) = NULL;
    IF @ReferencePrefix IS NOT NULL
        SET @ReferencePattern = REPLACE(REPLACE(REPLACE(REPLACE(@ReferencePrefix,
            N'~', N'~~'), N'%', N'~%'), N'_', N'~_'), N'[', N'~[') + N'%';

    -- Separate query shapes keep the unfiltered path on the clustered key
    -- and the filtered path eligible for a covered status/range seek.
    IF @Status IS NULL
        SELECT TOP (@Limit) Id, InvoiceReference, SupplierName, InvoiceAmount, OrderAmount, Status, Version
        FROM finance.InvoiceException
        WHERE (Id < @BeforeId OR @BeforeId IS NULL)
          AND (@ReferencePattern IS NULL OR InvoiceReference LIKE @ReferencePattern ESCAPE N'~')
        ORDER BY Id DESC OPTION (RECOMPILE);
    ELSE
        SELECT TOP (@Limit) Id, InvoiceReference, SupplierName, InvoiceAmount, OrderAmount, Status, Version
        FROM finance.InvoiceException
        WHERE Status = @Status AND (Id < @BeforeId OR @BeforeId IS NULL)
          AND (@ReferencePattern IS NULL OR InvoiceReference LIKE @ReferencePattern ESCAPE N'~')
        ORDER BY Id DESC OPTION (RECOMPILE);
END;
GO

CREATE OR ALTER PROCEDURE finance.GetInvoiceException @Id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SELECT invoice.Id, invoice.InvoiceReference, invoice.SupplierName, invoice.InvoiceAmount,
        invoice.OrderAmount, invoice.Status, invoice.Version, review.Id AS ReviewId,
        review.PreviousStatus, review.NewStatus, review.Note, review.ReviewedAtUtc
    FROM finance.InvoiceException AS invoice
    LEFT JOIN finance.InvoiceReview AS review ON review.InvoiceId = invoice.Id
    WHERE invoice.Id = @Id
    ORDER BY review.Id DESC;
END;
GO

CREATE OR ALTER PROCEDURE finance.ReviewInvoiceException
    @Id bigint,
    @ExpectedVersion varbinary(max),
    @NewStatus tinyint,
    @Note nvarchar(max),
    @Result tinyint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @CurrentStatus tinyint, @CurrentVersion binary(8);
    BEGIN TRY
        BEGIN TRANSACTION;
        SELECT @CurrentStatus = Status, @CurrentVersion = Version
        FROM finance.InvoiceException WITH (UPDLOCK, HOLDLOCK)
        WHERE Id = @Id;

        IF @CurrentVersion IS NULL
            SET @Result = 1;
        ELSE IF @ExpectedVersion IS NULL OR DATALENGTH(@ExpectedVersion) <> 8 OR @CurrentVersion <> @ExpectedVersion
            SET @Result = 2;
        ELSE IF @NewStatus IS NULL OR @NewStatus NOT IN (1,2) OR @CurrentStatus IN (@NewStatus, 2)
            OR DATALENGTH(@Note) > 800
            OR NULLIF(TRIM(N' ' + NCHAR(9) + NCHAR(10) + NCHAR(11) + NCHAR(12) + NCHAR(13) FROM @Note), N'') IS NULL
            SET @Result = 3;
        ELSE
        BEGIN
            UPDATE finance.InvoiceException SET Status = @NewStatus WHERE Id = @Id;
            INSERT finance.InvoiceReview (InvoiceId, PreviousStatus, NewStatus, Note)
            VALUES (@Id, @CurrentStatus, @NewStatus, @Note);
            SET @Result = 0;
        END;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE ROLE invoice_workbench;
GRANT EXECUTE ON OBJECT::finance.ListInvoiceExceptions TO invoice_workbench;
GRANT EXECUTE ON OBJECT::finance.GetInvoiceException TO invoice_workbench;
GRANT EXECUTE ON OBJECT::finance.ReviewInvoiceException TO invoice_workbench;
GO
