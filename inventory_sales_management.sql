
CREATE DATABASE InventoryManagementDB;
GO

USE InventoryManagementDB;
GO


CREATE TABLE Categories (
    CategoryID   INT IDENTITY(1,1) PRIMARY KEY,
    CategoryName NVARCHAR(100) NOT NULL UNIQUE,
    Description  NVARCHAR(255),
    IsActive     BIT DEFAULT 1
);
GO

CREATE TABLE Suppliers (
    SupplierID   INT IDENTITY(1,1) PRIMARY KEY,
    SupplierName NVARCHAR(150) NOT NULL,
    ContactName  NVARCHAR(100),
    Email        NVARCHAR(100),
    Phone        NVARCHAR(20),
    Address      NVARCHAR(255),
    Country      NVARCHAR(100),
    IsActive     BIT DEFAULT 1,
    CreatedAt    DATETIME DEFAULT GETDATE()
);
GO

CREATE TABLE Products (
    ProductID       INT IDENTITY(1,1) PRIMARY KEY,
    ProductName     NVARCHAR(150) NOT NULL,
    SKU             NVARCHAR(50)  NOT NULL UNIQUE,
    CategoryID      INT           NOT NULL,
    SupplierID      INT,
    Description     NVARCHAR(500),
    UnitPrice       DECIMAL(12,2) NOT NULL CHECK (UnitPrice >= 0),
    CostPrice       DECIMAL(12,2) NOT NULL CHECK (CostPrice >= 0),
    StockQuantity   INT           NOT NULL DEFAULT 0 CHECK (StockQuantity >= 0),
    ReorderLevel    INT           NOT NULL DEFAULT 10,
    ReorderQuantity INT           NOT NULL DEFAULT 50,
    Unit            NVARCHAR(20)  DEFAULT 'Piece',
    IsActive        BIT           DEFAULT 1,
    CreatedAt       DATETIME      DEFAULT GETDATE(),
    UpdatedAt       DATETIME      DEFAULT GETDATE(),
    CONSTRAINT FK_Products_Category FOREIGN KEY (CategoryID) REFERENCES Categories(CategoryID),
    CONSTRAINT FK_Products_Supplier FOREIGN KEY (SupplierID) REFERENCES Suppliers(SupplierID)
);
GO

CREATE TABLE Customers (
    CustomerID   INT IDENTITY(1,1) PRIMARY KEY,
    CustomerName NVARCHAR(150) NOT NULL,
    Email        NVARCHAR(100) UNIQUE,
    Phone        NVARCHAR(20),
    Address      NVARCHAR(255),
    City         NVARCHAR(100),
    Country      NVARCHAR(100) DEFAULT 'USA',
    CustomerType NVARCHAR(20)  CHECK (CustomerType IN ('Retail','Wholesale','Corporate')) DEFAULT 'Retail',
    LoyaltyPoints INT          DEFAULT 0,
    CreatedAt    DATETIME      DEFAULT GETDATE()
);
GO

CREATE TABLE Orders (
    OrderID       INT IDENTITY(1,1) PRIMARY KEY,
    CustomerID    INT          NOT NULL,
    OrderDate     DATETIME     NOT NULL DEFAULT GETDATE(),
    RequiredDate  DATE,
    ShippedDate   DATETIME,
    OrderStatus   NVARCHAR(20) CHECK (OrderStatus IN ('Pending','Processing','Shipped','Delivered','Cancelled')) DEFAULT 'Pending',
    ShippingCost  DECIMAL(10,2) DEFAULT 0,
    Discount      DECIMAL(5,2)  DEFAULT 0 CHECK (Discount BETWEEN 0 AND 100), -- percentage
    PaymentMethod NVARCHAR(50),
    Notes         NVARCHAR(500),
    CreatedAt     DATETIME     DEFAULT GETDATE(),
    CONSTRAINT FK_Orders_Customer FOREIGN KEY (CustomerID) REFERENCES Customers(CustomerID)
);
GO

CREATE TABLE OrderItems (
    OrderItemID INT IDENTITY(1,1) PRIMARY KEY,
    OrderID     INT           NOT NULL,
    ProductID   INT           NOT NULL,
    Quantity    INT           NOT NULL CHECK (Quantity > 0),
    UnitPrice   DECIMAL(12,2) NOT NULL,
    Discount    DECIMAL(5,2)  DEFAULT 0,
    LineTotal   AS (Quantity * UnitPrice * (1 - Discount / 100.0)) PERSISTED,
    CONSTRAINT FK_OrderItems_Order   FOREIGN KEY (OrderID)   REFERENCES Orders(OrderID),
    CONSTRAINT FK_OrderItems_Product FOREIGN KEY (ProductID) REFERENCES Products(ProductID)
);
GO

CREATE TABLE StockMovements (
    MovementID   INT IDENTITY(1,1) PRIMARY KEY,
    ProductID    INT          NOT NULL,
    MovementType NVARCHAR(20) CHECK (MovementType IN ('IN','OUT','ADJUSTMENT','RETURN')) NOT NULL,
    Quantity     INT          NOT NULL,
    ReferenceID  INT,          -- OrderID or PurchaseOrderID
    ReferenceType NVARCHAR(50),
    MovementDate DATETIME     DEFAULT GETDATE(),
    Notes        NVARCHAR(255),
    CreatedBy    NVARCHAR(100),
    CONSTRAINT FK_StockMovements_Product FOREIGN KEY (ProductID) REFERENCES Products(ProductID)
);
GO

CREATE TABLE PurchaseOrders (
    POID          INT IDENTITY(1,1) PRIMARY KEY,
    SupplierID    INT          NOT NULL,
    OrderDate     DATETIME     DEFAULT GETDATE(),
    ExpectedDate  DATE,
    ReceivedDate  DATETIME,
    POStatus      NVARCHAR(20) CHECK (POStatus IN ('Draft','Sent','Partial','Received','Cancelled')) DEFAULT 'Draft',
    TotalAmount   DECIMAL(12,2),
    Notes         NVARCHAR(500),
    CONSTRAINT FK_PO_Supplier FOREIGN KEY (SupplierID) REFERENCES Suppliers(SupplierID)
);
GO

CREATE TABLE PurchaseOrderItems (
    POItemID     INT IDENTITY(1,1) PRIMARY KEY,
    POID         INT           NOT NULL,
    ProductID    INT           NOT NULL,
    QuantityOrdered  INT       NOT NULL CHECK (QuantityOrdered > 0),
    QuantityReceived INT       DEFAULT 0,
    UnitCost     DECIMAL(12,2) NOT NULL,
    CONSTRAINT FK_POItems_PO      FOREIGN KEY (POID)      REFERENCES PurchaseOrders(POID),
    CONSTRAINT FK_POItems_Product FOREIGN KEY (ProductID) REFERENCES Products(ProductID)
);
GO

CREATE OR ALTER TRIGGER trg_DeductStockOnOrder
ON OrderItems
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    -- Check sufficient stock before deducting
    IF EXISTS (
        SELECT 1
        FROM Products p
        INNER JOIN inserted i ON p.ProductID = i.ProductID
        WHERE p.StockQuantity < i.Quantity
    )
    BEGIN
        RAISERROR('Insufficient stock for one or more products in the order.', 16, 1);
        ROLLBACK TRANSACTION;
        RETURN;
    END

    UPDATE p
    SET p.StockQuantity = p.StockQuantity - i.Quantity,
        p.UpdatedAt     = GETDATE()
    FROM Products p
    INNER JOIN inserted i ON p.ProductID = i.ProductID;

    -- Log stock movement
    INSERT INTO StockMovements (ProductID, MovementType, Quantity, ReferenceID, ReferenceType, Notes)
    SELECT i.ProductID, 'OUT', i.Quantity, i.OrderID, 'SalesOrder',
           CONCAT('Stock deducted for Order #', i.OrderID)
    FROM inserted i;
END;
GO

CREATE OR ALTER TRIGGER trg_RestoreStockOnDelete
ON OrderItems
AFTER DELETE
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE p
    SET p.StockQuantity = p.StockQuantity + d.Quantity,
        p.UpdatedAt     = GETDATE()
    FROM Products p
    INNER JOIN deleted d ON p.ProductID = d.ProductID;

    INSERT INTO StockMovements (ProductID, MovementType, Quantity, ReferenceID, ReferenceType, Notes)
    SELECT d.ProductID, 'RETURN', d.Quantity, d.OrderID, 'SalesOrder',
           CONCAT('Stock restored on Order #', d.OrderID, ' cancellation')
    FROM deleted d;
END;
GO

-- Trigger: Update stock when purchase order is received
CREATE OR ALTER TRIGGER trg_StockInOnPOReceived
ON PurchaseOrders
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    -- Only act when status changes to 'Received'
    IF EXISTS (SELECT 1 FROM inserted WHERE POStatus = 'Received')
       AND EXISTS (SELECT 1 FROM deleted WHERE POStatus <> 'Received')
    BEGIN
        UPDATE p
        SET p.StockQuantity = p.StockQuantity + poi.QuantityReceived,
            p.UpdatedAt     = GETDATE()
        FROM Products p
        INNER JOIN PurchaseOrderItems poi ON p.ProductID = poi.ProductID
        INNER JOIN inserted i ON poi.POID = i.POID;

        INSERT INTO StockMovements (ProductID, MovementType, Quantity, ReferenceID, ReferenceType, Notes)
        SELECT poi.ProductID, 'IN', poi.QuantityReceived, i.POID, 'PurchaseOrder',
               CONCAT('Stock received for PO #', i.POID)
        FROM PurchaseOrderItems poi
        INNER JOIN inserted i ON poi.POID = i.POID;
    END
END;
GO

CREATE OR ALTER TRIGGER trg_LowStockAlert
ON Products
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;


    IF EXISTS (
        SELECT 1 FROM inserted i
        WHERE i.StockQuantity <= i.ReorderLevel
    )
    BEGIN
  
        PRINT 'WARNING: One or more products have reached their reorder level.';
    END
END;
GO


CREATE OR ALTER PROCEDURE sp_MonthlySalesReport
    @Month INT,
    @Year  INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        @Month AS ReportMonth,
        @Year  AS ReportYear,
        COUNT(DISTINCT o.OrderID)     AS TotalOrders,
        COUNT(DISTINCT o.CustomerID)  AS UniqueCustomers,
        SUM(oi.Quantity)              AS UnitsSold,
        SUM(oi.LineTotal)             AS GrossRevenue,
        SUM(oi.LineTotal * (p.CostPrice / p.UnitPrice)) AS EstimatedCOGS,
        SUM(oi.LineTotal) - SUM(oi.LineTotal * (p.CostPrice / p.UnitPrice)) AS GrossProfit
    FROM Orders o
    INNER JOIN OrderItems oi ON o.OrderID    = oi.OrderID
    INNER JOIN Products   p  ON oi.ProductID = p.ProductID
    WHERE MONTH(o.OrderDate) = @Month
      AND YEAR(o.OrderDate)  = @Year
      AND o.OrderStatus NOT IN ('Cancelled');

   
    SELECT TOP 10
        p.ProductName,
        p.SKU,
        c.CategoryName,
        SUM(oi.Quantity)    AS UnitsSold,
        SUM(oi.LineTotal)   AS Revenue,
        AVG(oi.UnitPrice)   AS AvgSellingPrice
    FROM Orders o
    INNER JOIN OrderItems oi ON o.OrderID    = oi.OrderID
    INNER JOIN Products   p  ON oi.ProductID = p.ProductID
    INNER JOIN Categories c  ON p.CategoryID = c.CategoryID
    WHERE MONTH(o.OrderDate) = @Month
      AND YEAR(o.OrderDate)  = @Year
      AND o.OrderStatus NOT IN ('Cancelled')
    GROUP BY p.ProductName, p.SKU, c.CategoryName
    ORDER BY Revenue DESC;

  
    SELECT
        c.CategoryName,
        COUNT(DISTINCT o.OrderID) AS Orders,
        SUM(oi.Quantity)          AS UnitsSold,
        SUM(oi.LineTotal)         AS Revenue,
        CAST(SUM(oi.LineTotal) * 100.0 / NULLIF(SUM(SUM(oi.LineTotal)) OVER(), 0) AS DECIMAL(5,2)) AS RevenuePct
    FROM Orders o
    INNER JOIN OrderItems oi ON o.OrderID    = oi.OrderID
    INNER JOIN Products   p  ON oi.ProductID = p.ProductID
    INNER JOIN Categories c  ON p.CategoryID = c.CategoryID
    WHERE MONTH(o.OrderDate) = @Month
      AND YEAR(o.OrderDate)  = @Year
      AND o.OrderStatus NOT IN ('Cancelled')
    GROUP BY c.CategoryName
    ORDER BY Revenue DESC;
END;
GO


CREATE OR ALTER PROCEDURE sp_RevenueSummary
    @StartDate DATE,
    @EndDate   DATE
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        YEAR(o.OrderDate)  AS SaleYear,
        MONTH(o.OrderDate) AS SaleMonth,
        DATENAME(MONTH, o.OrderDate) AS MonthName,
        COUNT(DISTINCT o.OrderID)    AS TotalOrders,
        SUM(oi.Quantity)             AS TotalUnitsSold,
        SUM(oi.LineTotal)            AS TotalRevenue,
        AVG(oi.LineTotal)            AS AvgOrderValue,
        SUM(o.ShippingCost)          AS TotalShipping,
        SUM(oi.LineTotal) + SUM(o.ShippingCost) AS TotalBilling
    FROM Orders o
    INNER JOIN OrderItems oi ON o.OrderID = oi.OrderID
    WHERE CAST(o.OrderDate AS DATE) BETWEEN @StartDate AND @EndDate
      AND o.OrderStatus NOT IN ('Cancelled')
    GROUP BY YEAR(o.OrderDate), MONTH(o.OrderDate), DATENAME(MONTH, o.OrderDate)
    ORDER BY SaleYear, SaleMonth;
END;
GO

CREATE OR ALTER PROCEDURE sp_PlaceOrder
    @CustomerID    INT,
    @ProductList   NVARCHAR(MAX),  -- JSON: [{"ProductID":1,"Quantity":5}, ...]
    @PaymentMethod NVARCHAR(50),
    @Discount      DECIMAL(5,2) = 0,
    @Notes         NVARCHAR(500) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRANSACTION;

    BEGIN TRY
     
        DECLARE @OrderID INT;

        INSERT INTO Orders (CustomerID, PaymentMethod, Discount, Notes)
        VALUES (@CustomerID, @PaymentMethod, @Discount, @Notes);

        SET @OrderID = SCOPE_IDENTITY();

    
        INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice, Discount)
        SELECT
            @OrderID,
            p.ProductID,
            j.Quantity,
            p.UnitPrice,
            @Discount
        FROM OPENJSON(@ProductList)
        WITH (
            ProductID INT '$.ProductID',
            Quantity  INT '$.Quantity'
        ) j
        INNER JOIN Products p ON j.ProductID = p.ProductID;
        UPDATE Orders SET OrderStatus = 'Processing' WHERE OrderID = @OrderID;

        COMMIT TRANSACTION;

        SELECT @OrderID AS NewOrderID, 'Order placed successfully' AS Message;
    END TRY
    BEGIN CATCH
        ROLLBACK TRANSACTION;
        SELECT
            ERROR_NUMBER()    AS ErrorNumber,
            ERROR_MESSAGE()   AS ErrorMessage,
            ERROR_SEVERITY()  AS Severity;
    END CATCH;
END;
GO


CREATE OR ALTER PROCEDURE sp_TriggerReorders
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        p.ProductID,
        p.ProductName,
        p.SKU,
        s.SupplierName,
        s.Email AS SupplierEmail,
        p.StockQuantity  AS CurrentStock,
        p.ReorderLevel,
        p.ReorderQuantity AS SuggestedOrderQty,
        p.CostPrice,
        p.CostPrice * p.ReorderQuantity AS EstimatedCost
    FROM Products p
    LEFT JOIN Suppliers s ON p.SupplierID = s.SupplierID
    WHERE p.StockQuantity <= p.ReorderLevel
      AND p.IsActive = 1
    ORDER BY p.StockQuantity ASC;
END;
GO



CREATE OR ALTER VIEW vw_OrderDetails AS
SELECT
    o.OrderID,
    o.OrderDate,
    o.OrderStatus,
    c.CustomerID,
    c.CustomerName,
    c.CustomerType,
    c.City,
    p.ProductID,
    p.ProductName,
    p.SKU,
    cat.CategoryName,
    oi.Quantity,
    oi.UnitPrice,
    oi.Discount,
    oi.LineTotal,
    o.ShippingCost,
    oi.LineTotal + o.ShippingCost AS TotalBilled,
    (oi.UnitPrice - p.CostPrice) * oi.Quantity AS GrossProfitPerLine
FROM Orders o
INNER JOIN Customers  c   ON o.CustomerID   = c.CustomerID
INNER JOIN OrderItems oi  ON o.OrderID      = oi.OrderID
INNER JOIN Products   p   ON oi.ProductID   = p.ProductID
INNER JOIN Categories cat ON p.CategoryID   = cat.CategoryID;
GO
CREATE OR ALTER VIEW vw_InventoryStatus AS
SELECT
    p.ProductID,
    p.ProductName,
    p.SKU,
    c.CategoryName,
    s.SupplierName,
    p.StockQuantity,
    p.ReorderLevel,
    p.ReorderQuantity,
    p.UnitPrice,
    p.CostPrice,
    p.UnitPrice - p.CostPrice AS Margin,
    CAST((p.UnitPrice - p.CostPrice) * 100.0 / NULLIF(p.UnitPrice, 0) AS DECIMAL(5,2)) AS MarginPct,
    p.StockQuantity * p.CostPrice  AS StockValue,
    CASE
        WHEN p.StockQuantity = 0              THEN 'Out of Stock'
        WHEN p.StockQuantity <= p.ReorderLevel THEN 'Low Stock'
        ELSE 'In Stock'
    END AS StockStatus
FROM Products   p
LEFT JOIN Categories c ON p.CategoryID = c.CategoryID
LEFT JOIN Suppliers  s ON p.SupplierID = s.SupplierID
WHERE p.IsActive = 1;
GO

CREATE OR ALTER VIEW vw_CustomerPurchaseHistory AS
SELECT
    c.CustomerID,
    c.CustomerName,
    c.CustomerType,
    COUNT(DISTINCT o.OrderID)  AS TotalOrders,
    SUM(oi.Quantity)           AS TotalUnitsPurchased,
    SUM(oi.LineTotal)          AS TotalSpent,
    AVG(oi.LineTotal)          AS AvgOrderValue,
    MIN(o.OrderDate)           AS FirstOrderDate,
    MAX(o.OrderDate)           AS LastOrderDate,
    DATEDIFF(DAY, MAX(o.OrderDate), GETDATE()) AS DaysSinceLastOrder
FROM Customers  c
LEFT JOIN Orders     o  ON c.CustomerID = o.CustomerID AND o.OrderStatus NOT IN ('Cancelled')
LEFT JOIN OrderItems oi ON o.OrderID    = oi.OrderID
GROUP BY c.CustomerID, c.CustomerName, c.CustomerType;
GO


WITH MonthlyRevenue AS (
    SELECT
        YEAR(o.OrderDate)  AS SaleYear,
        MONTH(o.OrderDate) AS SaleMonth,
        SUM(oi.LineTotal)  AS Revenue
    FROM Orders o
    INNER JOIN OrderItems oi ON o.OrderID = oi.OrderID
    WHERE o.OrderStatus NOT IN ('Cancelled')
    GROUP BY YEAR(o.OrderDate), MONTH(o.OrderDate)
)
SELECT
    SaleYear,
    SaleMonth,
    Revenue,
    LAG(Revenue) OVER (ORDER BY SaleYear, SaleMonth) AS PrevMonthRevenue,
    CAST(
        (Revenue - LAG(Revenue) OVER (ORDER BY SaleYear, SaleMonth)) * 100.0
        / NULLIF(LAG(Revenue) OVER (ORDER BY SaleYear, SaleMonth), 0)
    AS DECIMAL(8,2)) AS MoM_Growth_Pct
FROM MonthlyRevenue
ORDER BY SaleYear, SaleMonth;
GO


SELECT
    p.ProductName,
    p.SKU,
    c.CategoryName,
    SUM(oi.Quantity)            AS TotalUnitsSold,
    SUM(oi.LineTotal)           AS TotalRevenue,
    SUM(p.CostPrice * oi.Quantity) AS TotalCost,
    SUM(oi.LineTotal) - SUM(p.CostPrice * oi.Quantity) AS TotalProfit,
    CAST(
        (SUM(oi.LineTotal) - SUM(p.CostPrice * oi.Quantity)) * 100.0
        / NULLIF(SUM(oi.LineTotal), 0)
    AS DECIMAL(5,2)) AS ProfitMarginPct,
    RANK() OVER (ORDER BY SUM(oi.LineTotal) DESC) AS RevenueRank
FROM OrderItems oi
INNER JOIN Products   p  ON oi.ProductID  = p.ProductID
INNER JOIN Categories c  ON p.CategoryID  = c.CategoryID
INNER JOIN Orders     o  ON oi.OrderID    = o.OrderID
WHERE o.OrderStatus NOT IN ('Cancelled')
GROUP BY p.ProductID, p.ProductName, p.SKU, c.CategoryName
ORDER BY TotalRevenue DESC;
GO

WITH CustomerMetrics AS (
    SELECT
        c.CustomerID,
        c.CustomerName,
        c.CustomerType,
        DATEDIFF(DAY, MAX(o.OrderDate), GETDATE()) AS Recency,
        COUNT(DISTINCT o.OrderID)                  AS Frequency,
        SUM(oi.LineTotal)                          AS Monetary
    FROM Customers  c
    LEFT JOIN Orders     o  ON c.CustomerID = o.CustomerID AND o.OrderStatus NOT IN ('Cancelled')
    LEFT JOIN OrderItems oi ON o.OrderID    = oi.OrderID
    GROUP BY c.CustomerID, c.CustomerName, c.CustomerType
)
SELECT
    CustomerID,
    CustomerName,
    CustomerType,
    Recency,
    Frequency,
    CAST(Monetary AS DECIMAL(12,2)) AS Monetary,
    CASE
        WHEN Recency <= 30  AND Frequency >= 5  AND Monetary >= 5000  THEN 'Champion'
        WHEN Recency <= 60  AND Frequency >= 3  AND Monetary >= 2000  THEN 'Loyal'
        WHEN Recency <= 90  AND Frequency >= 2                        THEN 'Potential Loyal'
        WHEN Recency > 180  AND Frequency = 1                         THEN 'Lost'
        ELSE 'At Risk'
    END AS CustomerSegment
FROM CustomerMetrics
ORDER BY Monetary DESC;
GO

SELECT
    p.ProductName,
    p.SKU,
    c.CategoryName,
    p.StockQuantity   AS CurrentStock,
    SUM(oi.Quantity)  AS UnitsSOld_Last90Days,
    CASE
        WHEN SUM(oi.Quantity) = 0 THEN NULL
        ELSE CAST(p.StockQuantity AS FLOAT) / (SUM(oi.Quantity) / 90.0)
    END AS DaysOfStockRemaining,
    p.StockQuantity * p.CostPrice AS TiedUpCapital
FROM Products   p
INNER JOIN Categories c  ON p.CategoryID  = c.CategoryID
LEFT JOIN OrderItems  oi ON p.ProductID   = oi.ProductID
LEFT JOIN Orders      o  ON oi.OrderID    = o.OrderID
    AND o.OrderDate >= DATEADD(DAY, -90, GETDATE())
    AND o.OrderStatus NOT IN ('Cancelled')
WHERE p.IsActive = 1
GROUP BY p.ProductID, p.ProductName, p.SKU, c.CategoryName, p.StockQuantity, p.CostPrice
ORDER BY DaysOfStockRemaining ASC;
GO

SELECT
    c.CategoryName,
    SUM(CASE WHEN MONTH(o.OrderDate) = 1  THEN oi.LineTotal ELSE 0 END) AS Jan,
    SUM(CASE WHEN MONTH(o.OrderDate) = 2  THEN oi.LineTotal ELSE 0 END) AS Feb,
    SUM(CASE WHEN MONTH(o.OrderDate) = 3  THEN oi.LineTotal ELSE 0 END) AS Mar,
    SUM(CASE WHEN MONTH(o.OrderDate) = 4  THEN oi.LineTotal ELSE 0 END) AS Apr,
    SUM(CASE WHEN MONTH(o.OrderDate) = 5  THEN oi.LineTotal ELSE 0 END) AS May,
    SUM(CASE WHEN MONTH(o.OrderDate) = 6  THEN oi.LineTotal ELSE 0 END) AS Jun,
    SUM(CASE WHEN MONTH(o.OrderDate) = 7  THEN oi.LineTotal ELSE 0 END) AS Jul,
    SUM(CASE WHEN MONTH(o.OrderDate) = 8  THEN oi.LineTotal ELSE 0 END) AS Aug,
    SUM(CASE WHEN MONTH(o.OrderDate) = 9  THEN oi.LineTotal ELSE 0 END) AS Sep,
    SUM(CASE WHEN MONTH(o.OrderDate) = 10 THEN oi.LineTotal ELSE 0 END) AS Oct,
    SUM(CASE WHEN MONTH(o.OrderDate) = 11 THEN oi.LineTotal ELSE 0 END) AS Nov,
    SUM(CASE WHEN MONTH(o.OrderDate) = 12 THEN oi.LineTotal ELSE 0 END) AS [Dec],
    SUM(oi.LineTotal) AS YearTotal
FROM Orders o
INNER JOIN OrderItems oi ON o.OrderID    = oi.OrderID
INNER JOIN Products   p  ON oi.ProductID = p.ProductID
INNER JOIN Categories c  ON p.CategoryID = c.CategoryID
WHERE YEAR(o.OrderDate) = YEAR(GETDATE())
  AND o.OrderStatus NOT IN ('Cancelled')
GROUP BY c.CategoryName
ORDER BY YearTotal DESC;
GO

