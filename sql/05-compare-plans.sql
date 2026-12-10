-- Run with the 100,000-row seed. STATISTICS XML returns actual plans for both queries.
SET NOCOUNT ON;
DECLARE @PageSize int = 16, @Offset int = 10000, @Cursor bigint;
SELECT @Cursor = Id FROM finance.InvoiceException
WHERE Status = 0 ORDER BY Id DESC OFFSET (@Offset - 1) ROWS FETCH NEXT 1 ROWS ONLY;
IF @Cursor IS NULL THROW 50105, 'Seed more open exceptions before comparing deep pages.', 1;

-- Confirm equivalence before collecting IO and plan data.
SELECT CONVERT(bigint, Id) AS Id, InvoiceReference, SupplierName, InvoiceAmount, OrderAmount, Status,
    CONVERT(binary(8), Version) AS Version
INTO #OffsetPage
FROM finance.InvoiceException WHERE Status = 0
ORDER BY Id DESC OFFSET @Offset ROWS FETCH NEXT @PageSize ROWS ONLY;
SELECT TOP (0) * INTO #KeysetPage FROM #OffsetPage;
INSERT #KeysetPage EXEC finance.ListInvoiceExceptions @Status = 0, @BeforeId = @Cursor, @Limit = @PageSize;
IF (SELECT COUNT(*) FROM #OffsetPage) <> @PageSize OR (SELECT COUNT(*) FROM #KeysetPage) <> @PageSize
    OR EXISTS (SELECT * FROM #OffsetPage EXCEPT SELECT * FROM #KeysetPage)
    THROW 50114, 'OFFSET and keyset queries returned different deep pages.', 1;
DROP TABLE #KeysetPage, #OffsetPage;
PRINT 'OFFSET and keyset deep pages match.';

SET STATISTICS IO, TIME ON;
SET STATISTICS XML ON;
PRINT 'OFFSET page';
SELECT Id, InvoiceReference, SupplierName, InvoiceAmount, OrderAmount, Status, Version
FROM finance.InvoiceException WHERE Status = 0
ORDER BY Id DESC OFFSET @Offset ROWS FETCH NEXT @PageSize ROWS ONLY;

PRINT 'Keyset page';
EXEC finance.ListInvoiceExceptions @Status = 0, @BeforeId = @Cursor, @Limit = @PageSize;
SET STATISTICS XML OFF;
SET STATISTICS IO, TIME OFF;
GO
