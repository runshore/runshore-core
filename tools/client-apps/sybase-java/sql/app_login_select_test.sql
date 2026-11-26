-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/app_login_select_test.sql
-- Run AS the runshore_app login. Must succeed: proves the login authenticates,
-- lands in runshore_app and can read all three tables. Read-only.
-------------------------------------------------------------------------------
select 'APP_LOGIN=' + suser_name()
go
select 'APP_DB=' + db_name()
go
select 'CUSTOMERS=' + convert(varchar(10), count(*)) from customers
go
select 'PRODUCTS=' + convert(varchar(10), count(*)) from products
go
select 'ORDERS=' + convert(varchar(10), count(*)) from customer_orders o join customers c on c.customer_id = o.customer_id
go
select 'APP_SELECT_TEST_END'
go
