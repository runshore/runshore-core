-- tools/client-apps/sybase-java/sql/check_app_storage.sql   (read-only, runs in master)
-- What runshore_app needs on the server: its two devices, the database and the logins.
set nocount on
go
select 'DEV_DATA=' + convert(varchar(2), count(*)) from master..sysdevices where name = 'runshore_app_data_dev'
select 'DEV_LOG=' + convert(varchar(2), count(*)) from master..sysdevices where name = 'runshore_app_log_dev'
select 'APPDB=' + convert(varchar(2), count(*)) from master..sysdatabases where name = 'runshore_app'
select 'APP_LOGINS=' + convert(varchar(2), count(*)) from master..syslogins where name in ('runshore_app', 'runshore_workload')
go
