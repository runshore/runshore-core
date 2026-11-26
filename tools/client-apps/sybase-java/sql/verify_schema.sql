-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/verify_schema.sql
-- READ-ONLY check that runshore_app has the agreed Customer Orders schema.
-- Prints one CHECK OK / CHECK FAIL line per item, then raises error 20010
-- (Level 16) if anything failed, so the executor reports FAIL.
-- SELECT / PRINT / RAISERROR only. Changes nothing.
-------------------------------------------------------------------------------

declare @bad int
select @bad = 0

if db_name() = 'runshore_app' print 'CHECK OK   database is runshore_app'
else begin print 'CHECK FAIL database is not runshore_app' select @bad = @bad + 1 end

-- tables exist and are owned by dbo
if exists (select 1 from sysobjects where name = 'customers' and type = 'U' and user_name(uid) = 'dbo') print 'CHECK OK   dbo.customers exists'
else begin print 'CHECK FAIL dbo.customers missing' select @bad = @bad + 1 end
if exists (select 1 from sysobjects where name = 'products' and type = 'U' and user_name(uid) = 'dbo') print 'CHECK OK   dbo.products exists'
else begin print 'CHECK FAIL dbo.products missing' select @bad = @bad + 1 end
if exists (select 1 from sysobjects where name = 'customer_orders' and type = 'U' and user_name(uid) = 'dbo') print 'CHECK OK   dbo.customer_orders exists'
else begin print 'CHECK FAIL dbo.customer_orders missing' select @bad = @bad + 1 end

-- locking scheme
if isnull(lockscheme(object_id('customers')), '') = 'datarows' print 'CHECK OK   customers lock datarows'
else begin print 'CHECK FAIL customers is not lock datarows' select @bad = @bad + 1 end
if isnull(lockscheme(object_id('products')), '') = 'datarows' print 'CHECK OK   products lock datarows'
else begin print 'CHECK FAIL products is not lock datarows' select @bad = @bad + 1 end
if isnull(lockscheme(object_id('customer_orders')), '') = 'datarows' print 'CHECK OK   customer_orders lock datarows'
else begin print 'CHECK FAIL customer_orders is not lock datarows' select @bad = @bad + 1 end

-- identity and defaults
if exists (select 1 from syscolumns where id = object_id('customer_orders') and name = 'order_id' and (status & 128) = 128) print 'CHECK OK   customer_orders.order_id is identity'
else begin print 'CHECK FAIL customer_orders.order_id is not identity' select @bad = @bad + 1 end
if exists (select 1 from syscolumns where id = object_id('customers') and name = 'created_at' and cdefault != 0) print 'CHECK OK   customers.created_at has a default'
else begin print 'CHECK FAIL customers.created_at has no default' select @bad = @bad + 1 end
if exists (select 1 from syscolumns where id = object_id('customer_orders') and name = 'created_at' and cdefault != 0) print 'CHECK OK   customer_orders.created_at has a default'
else begin print 'CHECK FAIL customer_orders.created_at has no default' select @bad = @bad + 1 end

-- indexes
if exists (select 1 from sysindexes where id = object_id('customers') and name = 'ux_customers_customer_id' and (status & 2) = 2) print 'CHECK OK   unique index ux_customers_customer_id'
else begin print 'CHECK FAIL unique index ux_customers_customer_id missing' select @bad = @bad + 1 end
if exists (select 1 from sysindexes where id = object_id('products') and name = 'ux_products_product_id' and (status & 2) = 2) print 'CHECK OK   unique index ux_products_product_id'
else begin print 'CHECK FAIL unique index ux_products_product_id missing' select @bad = @bad + 1 end
if exists (select 1 from sysindexes where id = object_id('customer_orders') and name = 'ux_customer_orders_order_id' and (status & 2) = 2) print 'CHECK OK   unique index ux_customer_orders_order_id'
else begin print 'CHECK FAIL unique index ux_customer_orders_order_id missing' select @bad = @bad + 1 end
if exists (select 1 from sysindexes where id = object_id('customer_orders') and name = 'ix_customer_orders_customer_id') print 'CHECK OK   index ix_customer_orders_customer_id'
else begin print 'CHECK FAIL index ix_customer_orders_customer_id missing' select @bad = @bad + 1 end

if @bad > 0
    raiserror 20010 'verify_schema.sql: %1! check(s) failed', @bad
else
    print 'VERIFY_SCHEMA_ALL_CHECKS_OK'
go
