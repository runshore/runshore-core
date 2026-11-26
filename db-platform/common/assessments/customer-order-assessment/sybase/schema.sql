DROP TABLE IF EXISTS customer_orders;

CREATE TABLE customer_orders (
    order_id      INTEGER NOT NULL PRIMARY KEY,
    customer_name VARCHAR(100) NULL,
    order_total   NUMERIC(12,2) NULL,
    created_at    DATETIME DEFAULT getdate() NULL
);
go

