DROP TABLE IF EXISTS customer_orders;

CREATE TABLE customer_orders (
order_id      INTEGER PRIMARY KEY,
customer_name VARCHAR(100),
order_total   NUMERIC(12,2),
created_at    TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
