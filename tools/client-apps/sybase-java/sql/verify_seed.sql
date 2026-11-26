-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/verify_seed.sql
-- READ-ONLY check that the demo data in runshore_app is present exactly once.
-- 10 CHECK lines; raises error 20020 (Level 16) if any fails.
-- Then shows the same join the application's GET /api/orders uses.
-------------------------------------------------------------------------------

declare @bad int
select @bad = 0

if db_name() = 'runshore_app' print 'CHECK OK   database is runshore_app'
else begin print 'CHECK FAIL database is not runshore_app' select @bad = @bad + 1 end

if (select count(*) from customers where customer_id in (1, 2, 3)) = 3 print 'CHECK OK   customers 1, 2, 3 present'
else begin print 'CHECK FAIL customers 1, 2, 3 not all present' select @bad = @bad + 1 end

if (select count(*) from products where product_id in (1001, 1002, 1003)) = 3 print 'CHECK OK   products 1001, 1002, 1003 present'
else begin print 'CHECK FAIL products 1001, 1002, 1003 not all present' select @bad = @bad + 1 end

if (select count(*) from customer_orders where customer_id = 1 and order_total = 1200.00) = 1 print 'CHECK OK   exactly one order: customer 1, 1200.00'
else begin print 'CHECK FAIL order customer 1, 1200.00 missing or duplicated' select @bad = @bad + 1 end
if (select count(*) from customer_orders where customer_id = 2 and order_total = 350.00) = 1 print 'CHECK OK   exactly one order: customer 2, 350.00'
else begin print 'CHECK FAIL order customer 2, 350.00 missing or duplicated' select @bad = @bad + 1 end
if (select count(*) from customer_orders where customer_id = 3 and order_total = 80.00) = 1 print 'CHECK OK   exactly one order: customer 3, 80.00'
else begin print 'CHECK FAIL order customer 3, 80.00 missing or duplicated' select @bad = @bad + 1 end

if not exists (select 1 from customers where customer_id in (1, 2, 3) and created_at is null) print 'CHECK OK   customers.created_at filled by default'
else begin print 'CHECK FAIL customers.created_at is null' select @bad = @bad + 1 end

if not exists (select 1 from customer_orders where created_at is null) print 'CHECK OK   customer_orders.created_at filled by default'
else begin print 'CHECK FAIL customer_orders.created_at is null' select @bad = @bad + 1 end

if (select count(distinct order_id) from customer_orders) = (select count(*) from customer_orders) print 'CHECK OK   order_id generated and unique'
else begin print 'CHECK FAIL order_id not unique' select @bad = @bad + 1 end

if (select count(*) from customer_orders o, customers c where c.customer_id = o.customer_id) >= 3 print 'CHECK OK   orders join to customers'
else begin print 'CHECK FAIL orders do not join to customers' select @bad = @bad + 1 end

if @bad > 0
    raiserror 20020 'verify_seed.sql: %1! check(s) failed', @bad
else
    print 'VERIFY_SEED_ALL_CHECKS_OK'
go

print '== orders as GET /api/orders returns them: order_id | customer_id | customer_name | order_total | created_at'
go
select o.order_id, o.customer_id, c.customer_name, o.order_total, o.created_at
from customer_orders o
join customers c on c.customer_id = o.customer_id
order by o.order_id
go
