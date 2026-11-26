-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/clean_workload_orders.sql
-- Removes every order from runshore_app.customer_orders, so a fresh start shows
-- 0 orders (dbplat-start-from-zero, 14 Nov; before, the 3 seed orders were kept).
-- customers and products (the seed reference data the workload orders from)
-- are not touched. sql/seed.sql re-creates the 3 seed orders only when
-- deploy.sh runs; the clean that follows every Start removes them again.
-- Run by workload.sh clean through execute_sql.sh (administrator, runshore_app
-- only). Prints RUNSHORE_CLEAN before=N removed=N after=N.
-------------------------------------------------------------------------------

if db_name() != 'runshore_app'
begin
    raiserror 20000 'clean_workload_orders.sql must run in runshore_app only'
    select syb_quit()
end
go

declare @before int, @removed int, @after int
select @before = count(*) from customer_orders
delete from customer_orders
select @removed = @@rowcount
select @after = count(*) from customer_orders
print 'RUNSHORE_CLEAN before=%1! removed=%2! after=%3!', @before, @removed, @after
go
