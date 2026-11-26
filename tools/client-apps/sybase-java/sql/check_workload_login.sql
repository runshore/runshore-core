-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/check_workload_login.sql
-- READ-ONLY: does the server login runshore_workload exist? Prints
-- LOGIN_EXISTS=0|1 and USER_EXISTS=0|1 (database user in runshore_app).
-------------------------------------------------------------------------------
select 'LOGIN_EXISTS=' + convert(varchar(5), count(*)) from master..syslogins where name = 'runshore_workload'
go
select 'USER_EXISTS=' + convert(varchar(5), count(*)) from sysusers where name = 'runshore_workload'
go
