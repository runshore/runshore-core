-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/verify_app_login.sql
-- READ-ONLY (run as the administrator through execute_sql.sh): proves the
-- runshore_app login is set up with least privilege. 11 CHECK lines; raises
-- error 20030 (Level 16) if any fails. Then lists its permissions
-- (sp_helprotect) as evidence. Changes nothing.
-------------------------------------------------------------------------------
declare @bad int, @suid int, @uid int
select @bad = 0
select @suid = suid from master..syslogins where name = 'runshore_app'
select @uid = uid from sysusers where name = 'runshore_app'

if @suid is not null print 'CHECK OK   login runshore_app exists'
else begin print 'CHECK FAIL login runshore_app missing' select @bad = @bad + 1 end

if exists (select 1 from master..syslogins where suid = @suid and dbname = 'runshore_app') print 'CHECK OK   default database is runshore_app'
else begin print 'CHECK FAIL default database is not runshore_app' select @bad = @bad + 1 end

if exists (select 1 from master..syslogins where suid = @suid and (status & 2) = 0) print 'CHECK OK   login is not locked'
else begin print 'CHECK FAIL login is locked or missing' select @bad = @bad + 1 end

if @uid is not null and exists (select 1 from sysusers where uid = @uid and suid = @suid) print 'CHECK OK   database user runshore_app mapped to the login'
else begin print 'CHECK FAIL database user runshore_app not mapped to the login' select @bad = @bad + 1 end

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

if not exists (select 1 from sysprotects where uid = @uid and action != 193 and protecttype in (0, 1)) print 'CHECK OK   no grants other than SELECT'
else begin print 'CHECK FAIL login has grants other than SELECT' select @bad = @bad + 1 end

if @bad > 0
    raiserror 20030 'verify_app_login.sql: %1! check(s) failed', @bad
else
    print 'VERIFY_APP_LOGIN_ALL_CHECKS_OK'
go

print '== sp_helprotect runshore_app'
go
exec sp_helprotect 'runshore_app'
go
