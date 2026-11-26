-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/workload_login_select_test.sql
-- Run AS runshore_workload. Must succeed: login, database, reads. Read-only.
-------------------------------------------------------------------------------
select 'APP_LOGIN=' + suser_name()
go
select 'APP_DB=' + db_name()
go
select 'CUSTOMERS=' + convert(varchar(10), count(*)) from customers
go
select 'PRODUCTS=' + convert(varchar(10), count(*)) from products
go
select 'ORDERS=' + convert(varchar(10), count(*)) from customer_orders
go
select 'APP_SELECT_TEST_END'
go
