Overview
A relational database for end to end inventory and sales tracking. The system handles stock levels purchase orders customer orders and provides deep sales analytics through stored procedures views and complex queries
Features
Designed and implemented a relational database for inventory and sales tracking. Created stored procedures to generate monthly sales reports and revenue summaries. Developed triggers to automatically update stock after order placement. Used complex SQL queries with JOIN GROUP BY and aggregate functions for data analysis. Implemented transaction handling to ensure data integrity
Database Tables

Categories
Suppliers
Products
Customers
Orders
OrderItems
StockMovements
PurchaseOrders
PurchaseOrderItems

Triggers

Auto deducts stock when an order item is placed
Restores stock when an order is cancelled
Updates stock when a purchase order is marked as received
Alerts when a product falls to or below its reorder level

Stored Procedures

sp_MonthlySalesReport generates full sales breakdown for any given month
sp_RevenueSummary revenue summary across a custom date range
sp_PlaceOrder places a new order with full transaction handling and rollback on failure
sp_TriggerReorders lists all products that need restocking

Views

vw_OrderDetails full order breakdown with product and customer info
vw_InventoryStatus current stock levels with health status labels
vw_CustomerPurchaseHistory purchase history and spending per customer

How to Run
1 Open SQL Server Management Studio
2 Run the script inventory_sales_management.sql
3 The database InventoryManagementDB will be created automatically with all tables triggers procedures views and sample data

Tech Stack

SQL Server
T-SQL
Stored Procedures
Triggers
Views
Window Functions
Transaction Handling
JSON support via OPENJSON
