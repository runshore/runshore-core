SELECT
    e.order_id,
    COALESCE(c.row_count, 0) AS row_count,
    CASE WHEN COALESCE(c.row_count, 0) > 0 THEN 'FOUND' ELSE 'NOT_FOUND' END AS actual,
    CASE
        WHEN e.expected_found AND COALESCE(c.row_count, 0) > 0 THEN 'PASS'
        WHEN NOT e.expected_found AND COALESCE(c.row_count, 0) = 0 THEN 'PASS'
        ELSE 'FAIL'
    END AS result
FROM (VALUES
    (5001, true),
    (5002, true),
    (5003, true),
    (9999, true),
    (10000, false)
) AS e(order_id, expected_found)
LEFT JOIN (
    SELECT order_id, count(*) AS row_count
    FROM customer_orders
    WHERE order_id IN (5001, 5002, 5003, 9999, 10000)
    GROUP BY order_id
) c ON c.order_id = e.order_id
ORDER BY e.order_id;
