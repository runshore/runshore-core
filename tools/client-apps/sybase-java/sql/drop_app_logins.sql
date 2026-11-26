-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/drop_app_logins.sql   (used by teardown.sh)
-- Removes the two application logins of the Customer Orders app:
--   runshore_workload and runshore_app: database user in runshore_app, then
--   the server login. Only these two names; nothing else is dropped.
-- Safe to rerun: each step runs only if the user / login still exists.
-- Run with the app and workload stopped (a login with open sessions cannot be
-- dropped; ASE then reports an error and teardown stops).
-------------------------------------------------------------------------------
if db_name() != 'runshore_app'
begin
    raiserror 20000 'drop_app_logins.sql must run in runshore_app only'
    select syb_quit()
end
go
if exists (select 1 from sysusers where name = 'runshore_workload')
    exec sp_dropuser 'runshore_workload'
go
if exists (select 1 from sysusers where name = 'runshore_app')
    exec sp_dropuser 'runshore_app'
go
if exists (select 1 from master..syslogins where name = 'runshore_workload')
    exec master..sp_droplogin 'runshore_workload'
go
if exists (select 1 from master..syslogins where name = 'runshore_app')
    exec master..sp_droplogin 'runshore_app'
go
select 'LOGINS_LEFT=' + convert(varchar(5), count(*)) from master..syslogins where name in ('runshore_app', 'runshore_workload')
go
select 'USERS_LEFT=' + convert(varchar(5), count(*)) from sysusers where name in ('runshore_app', 'runshore_workload')
go
