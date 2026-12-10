-- Run after seeding. The nested review transactions remain inside this rollback.
SET NOCOUNT ON;
SET XACT_ABORT ON;
BEGIN TRY
    BEGIN TRANSACTION;
    DECLARE @Id bigint, @Version binary(8), @NewVersion binary(8), @Result tinyint;
    SELECT TOP (1) @Id = Id, @Version = Version
    FROM finance.InvoiceException AS invoice
    WHERE Status = 0 AND NOT EXISTS (SELECT 1 FROM finance.InvoiceReview WHERE InvoiceId = invoice.Id)
    ORDER BY Id;
    IF @Id IS NULL THROW 50100, 'Seed an open exception without prior reviews first.', 1;

    DECLARE @Details table (
        Id bigint, InvoiceReference nvarchar(30), SupplierName nvarchar(120),
        InvoiceAmount decimal(19,2), OrderAmount decimal(19,2), Status tinyint, Version binary(8),
        ReviewId bigint, PreviousStatus tinyint, NewStatus tinyint, Note nvarchar(400), ReviewedAtUtc datetime2(3)
    );
    INSERT @Details EXEC finance.GetInvoiceException @Id = 0;
    IF EXISTS (SELECT 1 FROM @Details)
        THROW 50106, 'Details returned an invoice for a missing ID.', 1;

    INSERT @Details EXEC finance.GetInvoiceException @Id;
    IF (SELECT COUNT(*) FROM @Details) <> 1 OR NOT EXISTS (
        SELECT 1 FROM @Details WHERE Id = @Id AND Version = @Version AND ReviewId IS NULL
    ) THROW 50107, 'Details did not return an invoice without reviews.', 1;

    EXEC finance.ReviewInvoiceException 0, @Version, 1, N'Missing invoice', @Result OUTPUT;
    IF COALESCE(@Result, 255) <> 1 THROW 50108, 'Review did not report a missing invoice.', 1;

    DECLARE @LongVersion varbinary(9) = @Version + 0x00;
    DECLARE @LongNote nvarchar(max) = REPLICATE(N'x', 400) + N' ';
    DECLARE @BlankNote nvarchar(2) = NCHAR(9) + NCHAR(10);
    SET @Result = NULL;
    EXEC finance.ReviewInvoiceException @Id, @LongVersion, 1, N'Invalid token', @Result OUTPUT;
    IF COALESCE(@Result, 255) <> 2 THROW 50109, 'An oversized version was accepted.', 1;
    SET @Result = NULL;
    EXEC finance.ReviewInvoiceException @Id, @Version, 1, @LongNote, @Result OUTPUT;
    IF COALESCE(@Result, 255) <> 3 THROW 50110, 'An oversized review note was accepted.', 1;
    SET @Result = NULL;
    EXEC finance.ReviewInvoiceException @Id, @Version, 1, @BlankNote, @Result OUTPUT;
    IF COALESCE(@Result, 255) <> 3 THROW 50111, 'A blank review note was accepted.', 1;
    IF EXISTS (SELECT 1 FROM finance.InvoiceReview WHERE InvoiceId = @Id)
        THROW 50112, 'An invalid review wrote an audit row.', 1;

    SET @Result = NULL;
    EXEC finance.ReviewInvoiceException @Id, @Version, 1, N'Checking freight variance', @Result OUTPUT;
    IF COALESCE(@Result, 255) <> 0 OR NOT EXISTS (
        SELECT 1 FROM finance.InvoiceException WHERE Id = @Id AND Status = 1 AND Version <> @Version
    ) OR NOT EXISTS (
        SELECT 1 FROM finance.InvoiceReview
        WHERE InvoiceId = @Id AND PreviousStatus = 0 AND NewStatus = 1 AND Note = N'Checking freight variance'
    ) THROW 50101, 'Hold did not change status and version and write the audit transition.', 1;

    SET @Result = NULL;
    EXEC finance.ReviewInvoiceException @Id, @Version, 2, N'Stale review', @Result OUTPUT;
    IF COALESCE(@Result, 255) <> 2 OR (SELECT COUNT(*) FROM finance.InvoiceReview WHERE InvoiceId = @Id) <> 1
        THROW 50102, 'A stale edit changed the invoice or audited a review.', 1;

    SELECT @NewVersion = Version FROM finance.InvoiceException WHERE Id = @Id;
    SET @Result = NULL;
    EXEC finance.ReviewInvoiceException @Id, @NewVersion, 2, N'Freight charge confirmed', @Result OUTPUT;
    IF COALESCE(@Result, 255) <> 0 OR (SELECT COUNT(*) FROM finance.InvoiceReview WHERE InvoiceId = @Id) <> 2
        THROW 50103, 'Clear did not write exactly one new audit row.', 1;

    SELECT @NewVersion = Version FROM finance.InvoiceException WHERE Id = @Id;
    DELETE FROM @Details;
    INSERT @Details EXEC finance.GetInvoiceException @Id;
    IF (SELECT COUNT(*) FROM @Details WHERE Id = @Id AND Status = 2 AND Version = @NewVersion AND ReviewedAtUtc IS NOT NULL) <> 2
        OR NOT EXISTS (SELECT 1 FROM @Details WHERE PreviousStatus = 0 AND NewStatus = 1 AND Note = N'Checking freight variance')
        OR NOT EXISTS (SELECT 1 FROM @Details WHERE PreviousStatus = 1 AND NewStatus = 2 AND Note = N'Freight charge confirmed')
        THROW 50113, 'Details did not return both review transitions with the current invoice.', 1;

    SET @Result = NULL;
    EXEC finance.ReviewInvoiceException @Id, @NewVersion, 1, N'Invalid reopen', @Result OUTPUT;
    IF COALESCE(@Result, 255) <> 3 OR NOT EXISTS (
        SELECT 1 FROM finance.InvoiceException WHERE Id = @Id AND Status = 2 AND Version = @NewVersion
    ) OR (SELECT COUNT(*) FROM finance.InvoiceReview WHERE InvoiceId = @Id) <> 2
        THROW 50104, 'A cleared invoice changed status.', 1;

    ROLLBACK TRANSACTION;
    PRINT 'Review workflow checks passed.';
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO
