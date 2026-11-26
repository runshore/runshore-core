SELECT COUNT(*) AS customer_count
FROM customers;

SELECT COUNT(*) AS order_count
FROM customer_orders;

SELECT
    customer_id,
    COUNT(*) AS orders
FROM customer_orders
GROUP BY customer_id;
