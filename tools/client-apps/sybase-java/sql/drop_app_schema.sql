-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/drop_app_schema.sql   (used by teardown.sh)
-- DROPS the three Customer Orders tables in runshore_app (customer_orders,
-- products, customers) and with them ALL their rows. Irreversible; teardown
-- exports the rows first (export_app_data.sql). The database runshore_app, its
-- devices and every other database (assessmentdb included) are not touched.
-- Safe to rerun: a table is dropped only if it exists.
-------------------------------------------------------------------------------
if db_name() != 'runshore_app'
begin
    raiserror 20000 'drop_app_schema.sql must run in runshore_app only'
    select syb_quit()
end
go
if object_id('customer_orders') is not null execute ('drop table customer_orders')
go
if object_id('products') is not null execute ('drop table products')
go
if object_id('customers') is not null execute ('drop table customers')
go
select 'TABLES_LEFT=' + convert(varchar(5), count(*)) from sysobjects
where type = 'U' and name in ('customers', 'products', 'customer_orders')
go
