-- tools/client-apps/sybase-java/sql/drop_app_logins_master.sql   (runs in master)
-- Used by teardown.sh only when the runshore_app database does not exist (so there are no
-- database users): drops the two app logins if they are still on the server.
use master
go
if exists (select 1 from master..syslogins where name = 'runshore_workload')
    exec sp_droplogin 'runshore_workload'
go
if exists (select 1 from master..syslogins where name = 'runshore_app')
    exec sp_droplogin 'runshore_app'
go
set nocount on
go
select 'LOGINS_LEFT=' + convert(varchar(2), count(*)) from master..syslogins where name in ('runshore_app', 'runshore_workload')
go
