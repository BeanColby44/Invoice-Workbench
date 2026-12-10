-- Run on a disposable database. Set the session's InvoiceSeedRows to 100000 to compare queue plans.
DECLARE @Rows int = COALESCE(CONVERT(int, SESSION_CONTEXT(N'InvoiceSeedRows')), 42);
IF @Rows NOT BETWEEN 1 AND 100000
    THROW 50003, 'Seed size must be between 1 and 100,000.', 1;
IF EXISTS (SELECT 1 FROM finance.InvoiceException)
    THROW 50002, 'Seed requires an empty invoice table.', 1;

WITH Digits(n) AS
(
    SELECT n FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) AS digits(n)
),
Numbers(n) AS
(
    SELECT a.n + 10*b.n + 100*c.n + 1000*d.n + 10000*e.n + 1
    FROM Digits AS a CROSS JOIN Digits AS b CROSS JOIN Digits AS c CROSS JOIN Digits AS d CROSS JOIN Digits AS e
)
INSERT finance.InvoiceException (InvoiceReference, SupplierName, InvoiceAmount, OrderAmount, Status)
SELECT TOP (@Rows) CONCAT(N'INV-', 10400 + n),
    CHOOSE(n % 4 + 1, N'Cedar Office Supply', N'Harbor Freight Services', N'Marlowe Packaging', N'Aster Facilities'),
    295 + 27.45 * n, 290 + 25 * n,
    CASE WHEN n % 7 = 0 THEN 2 WHEN n % 5 = 0 THEN 1 ELSE 0 END
FROM Numbers
ORDER BY n;
GO
