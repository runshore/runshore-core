-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/grant_app_login.sql
-- Maps the server login runshore_app into runshore_app and grants SELECT on
-- the three application tables (owner dbo, verified by inspect_schema.sql).
-- Nothing else: no insert/update/delete, no DDL, no roles, not dbo, no alias.
-- Converges: any INSERT/UPDATE/DELETE granted to runshore_app outside this
-- script (e.g. by hand) is revoked, so every run ends at SELECT only. Writes
-- belong to the separate login runshore_workload (grant_workload_login.sql).
-- Each grant/revoke runs only if its table exists, so deploy.sh can map the
-- user before the schema exists (the app then starts on an empty view) and
-- run this again after the schema to grant SELECT.
-- Safe to rerun: the user is added only if missing; re-granting is harmless;
-- a revoke runs only if a write grant is actually there (no warning otherwise).
-- Contains no password. Requires the login to exist (created by the
-- provisioning script from the Secret runshore-app-credentials).
-------------------------------------------------------------------------------
if db_name() != 'runshore_app'
begin
    raiserror 20000 'grant_app_login.sql must run in runshore_app only'
    select syb_quit()
end
go

if not exists (select 1 from master..syslogins where name = 'runshore_app')
begin
    raiserror 20031 'login runshore_app does not exist: run the provisioning script'
    select syb_quit()
end
go

if not exists (select 1 from sysusers where name = 'runshore_app')
    exec sp_adduser 'runshore_app'
go

if object_id('dbo.customers') is not null execute ('grant select on dbo.customers to runshore_app')
go
if object_id('dbo.products') is not null execute ('grant select on dbo.products to runshore_app')
go
if object_id('dbo.customer_orders') is not null execute ('grant select on dbo.customer_orders to runshore_app')
go

-- converge to SELECT only
if exists (select 1 from sysprotects where id = object_id('dbo.customers') and uid = user_id('runshore_app')
           and action in (195, 196, 197) and protecttype in (0, 1))
    execute ('revoke insert, update, delete on dbo.customers from runshore_app')
go
if exists (select 1 from sysprotects where id = object_id('dbo.products') and uid = user_id('runshore_app')
           and action in (195, 196, 197) and protecttype in (0, 1))
    execute ('revoke insert, update, delete on dbo.products from runshore_app')
go
if exists (select 1 from sysprotects where id = object_id('dbo.customer_orders') and uid = user_id('runshore_app')
           and action in (195, 196, 197) and protecttype in (0, 1))
    execute ('revoke insert, update, delete on dbo.customer_orders from runshore_app')
go

print 'RUNSHORE_APP_GRANTS_APPLIED (informational only; run verify_app_login.sql)'
go
