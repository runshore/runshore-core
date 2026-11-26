-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/grant_workload_login.sql
-- Maps the server login runshore_workload into runshore_app and grants exactly
-- what the Customer Orders workload needs:
--   SELECT on customers, products, customer_orders
--   INSERT, UPDATE on customer_orders
-- Nothing else: no DELETE, no writes to customers/products, no DDL, no roles,
-- not dbo, no alias. The application login runshore_app stays SELECT only.
-- Safe to rerun. Contains no password.
-------------------------------------------------------------------------------
if db_name() != 'runshore_app'
begin
    raiserror 20000 'grant_workload_login.sql must run in runshore_app only'
    select syb_quit()
end
go

if not exists (select 1 from master..syslogins where name = 'runshore_workload')
begin
    raiserror 20031 'login runshore_workload does not exist: run the provisioning script'
    select syb_quit()
end
go

if not exists (select 1 from sysusers where name = 'runshore_workload')
    exec sp_adduser 'runshore_workload'
go

grant select on dbo.customers to runshore_workload
go
grant select on dbo.products to runshore_workload
go
grant select on dbo.customer_orders to runshore_workload
go
grant insert, update on dbo.customer_orders to runshore_workload
go

print 'RUNSHORE_WORKLOAD_GRANTS_APPLIED (informational only; run verify_workload_login.sql)'
go
