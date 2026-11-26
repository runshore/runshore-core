-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/export_app_data.sql   (used by teardown.sh)
-- READ-ONLY. Lists every row of the three application tables, so teardown can
-- keep them as evidence before the tables are dropped. Prints row counts as
-- EXPORT_<table>=<n>. Safe when a table does not exist (skipped).
-------------------------------------------------------------------------------
if object_id('customers') is not null
    execute ('select ''EXPORT_customers='' + convert(varchar(10), count(*)) from customers
              select customer_id, customer_name, email_address, created_at from customers order by customer_id')
go
if object_id('products') is not null
    execute ('select ''EXPORT_products='' + convert(varchar(10), count(*)) from products
              select product_id, product_name, price from products order by product_id')
go
if object_id('customer_orders') is not null
    execute ('select ''EXPORT_customer_orders='' + convert(varchar(10), count(*)) from customer_orders
              select order_id, customer_id, order_total, created_at from customer_orders order by order_id')
go
