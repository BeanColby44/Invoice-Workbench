-- Execute in a new, empty database.
SET XACT_ABORT ON;
GO
CREATE SCHEMA finance AUTHORIZATION dbo;
GO
CREATE TABLE finance.InvoiceException
(
    Id bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_InvoiceException PRIMARY KEY CLUSTERED,
    InvoiceReference nvarchar(30) NOT NULL CONSTRAINT UQ_InvoiceReference UNIQUE,
    SupplierName nvarchar(120) NOT NULL,
    InvoiceAmount decimal(19,2) NOT NULL CONSTRAINT CK_InvoicePositive CHECK (InvoiceAmount >= 0),
    OrderAmount decimal(19,2) NOT NULL CONSTRAINT CK_OrderPositive CHECK (OrderAmount >= 0),
    Status tinyint NOT NULL CONSTRAINT DF_InvoiceStatus DEFAULT 0 CONSTRAINT CK_InvoiceStatus CHECK (Status IN (0,1,2)),
    Version rowversion NOT NULL,
    CONSTRAINT CK_InvoiceVariance CHECK (InvoiceAmount <> OrderAmount)
);
CREATE INDEX IX_InvoiceException_Status_Id
    ON finance.InvoiceException (Status, Id DESC)
    INCLUDE (InvoiceReference, SupplierName, InvoiceAmount, OrderAmount, Version);

CREATE TABLE finance.InvoiceReview
(
    Id bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_InvoiceReview PRIMARY KEY,
    InvoiceId bigint NOT NULL CONSTRAINT FK_Review_Invoice REFERENCES finance.InvoiceException(Id),
    PreviousStatus tinyint NOT NULL,
    NewStatus tinyint NOT NULL,
    Note nvarchar(400) NOT NULL,
    ReviewedAtUtc datetime2(3) NOT NULL CONSTRAINT DF_ReviewedAt DEFAULT SYSUTCDATETIME(),
    CONSTRAINT CK_ReviewTransition CHECK (
        (PreviousStatus = 0 AND NewStatus IN (1,2)) OR (PreviousStatus = 1 AND NewStatus = 2)
    )
);
CREATE INDEX IX_InvoiceReview_InvoiceId_Id ON finance.InvoiceReview(InvoiceId, Id DESC);
GO
