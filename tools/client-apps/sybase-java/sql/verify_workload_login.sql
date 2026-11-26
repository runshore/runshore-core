-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/verify_workload_login.sql
-- READ-ONLY (administrator, through execute_sql.sh): proves runshore_workload
-- has exactly the agreed privileges. 14 CHECK lines; error 20032 if any fails.
-- Also re-checks that runshore_app is still SELECT only. Changes nothing.
-- sysprotects action codes: 193 SELECT, 195 INSERT, 196 DELETE, 197 UPDATE.
-------------------------------------------------------------------------------
declare @bad int, @suid int, @uid int, @app_uid int
select @bad = 0
select @suid = suid from master..syslogins where name = 'runshore_workload'
select @uid = uid from sysusers where name = 'runshore_workload'
select @app_uid = uid from sysusers where name = 'runshore_app'

if @suid is not null print 'CHECK OK   login runshore_workload exists'
else begin print 'CHECK FAIL login runshore_workload missing' select @bad = @bad + 1 end

if exists (select 1 from master..syslogins where suid = @suid and dbname = 'runshore_app') print 'CHECK OK   default database is runshore_app'
else begin print 'CHECK FAIL default database is not runshore_app' select @bad = @bad + 1 end

if exists (select 1 from master..syslogins where suid = @suid and (status & 2) = 0) print 'CHECK OK   login is not locked'
else begin print 'CHECK FAIL login is locked or missing' select @bad = @bad + 1 end

if @uid is not null and exists (select 1 from sysusers where uid = @uid and suid = @suid) print 'CHECK OK   database user runshore_workload mapped to the login'
else begin print 'CHECK FAIL database user runshore_workload not mapped to the login' select @bad = @bad + 1 end

if not exists (select 1 from sysusers where name = 'dbo' and suid = @suid) print 'CHECK OK   login is not the database owner'
else begin print 'CHECK FAIL login is the database owner' select @bad = @bad + 1 end

if not exists (select 1 from sysalternates where suid = @suid) print 'CHECK OK   login has no alias in runshore_app'
else begin print 'CHECK FAIL login is aliased to another user' select @bad = @bad + 1 end

if not exists (select 1 from master..sysloginroles lr, master..syssrvroles r
               where lr.srid = r.srid and lr.suid = @suid
                 and r.name in ('sa_role', 'sso_role', 'oper_role', 'sybase_ts_role')) print 'CHECK OK   no administrator roles'
else begin print 'CHECK FAIL login holds an administrator role' select @bad = @bad + 1 end

if exists (select 1 from sysprotects where id = object_id('dbo.customers') and uid = @uid and action = 193 and protecttype in (0, 1)) print 'CHECK OK   SELECT granted on customers'
else begin print 'CHECK FAIL SELECT not granted on customers' select @bad = @bad + 1 end
if exists (select 1 from sysprotects where id = object_id('dbo.products') and uid = @uid and action = 193 and protecttype in (0, 1)) print 'CHECK OK   SELECT granted on products'
else begin print 'CHECK FAIL SELECT not granted on products' select @bad = @bad + 1 end
if exists (select 1 from sysprotects where id = object_id('dbo.customer_orders') and uid = @uid and action = 193 and protecttype in (0, 1)) print 'CHECK OK   SELECT granted on customer_orders'
else begin print 'CHECK FAIL SELECT not granted on customer_orders' select @bad = @bad + 1 end
if exists (select 1 from sysprotects where id = object_id('dbo.customer_orders') and uid = @uid and action = 195 and protecttype in (0, 1)) print 'CHECK OK   INSERT granted on customer_orders'
else begin print 'CHECK FAIL INSERT not granted on customer_orders' select @bad = @bad + 1 end
if exists (select 1 from sysprotects where id = object_id('dbo.customer_orders') and uid = @uid and action = 197 and protecttype in (0, 1)) print 'CHECK OK   UPDATE granted on customer_orders'
else begin print 'CHECK FAIL UPDATE not granted on customer_orders' select @bad = @bad + 1 end

if not exists (select 1 from sysprotects where uid = @uid and protecttype in (0, 1)
               and not (action = 193 and id in (object_id('dbo.customers'), object_id('dbo.products'), object_id('dbo.customer_orders')))
               and not (action in (195, 197) and id = object_id('dbo.customer_orders'))) print 'CHECK OK   no other grants (no DELETE, no writes to customers/products)'
else begin print 'CHECK FAIL login has grants beyond the agreed set' select @bad = @bad + 1 end

if not exists (select 1 from sysprotects where uid = @app_uid and action != 193 and protecttype in (0, 1)) print 'CHECK OK   runshore_app is still SELECT only'
else begin print 'CHECK FAIL runshore_app has grants other than SELECT' select @bad = @bad + 1 end

if @bad > 0
    raiserror 20032 'verify_workload_login.sql: %1! check(s) failed', @bad
else
    print 'VERIFY_WORKLOAD_LOGIN_ALL_CHECKS_OK'
go

print '== sp_helprotect runshore_workload'
go
exec sp_helprotect 'runshore_workload'
go
