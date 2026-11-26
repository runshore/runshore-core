-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/inspect_schema.sql
--
-- Purpose : READ-ONLY inspection of the runshore_app database before the
--           Customer Orders schema is created or changed.
-- Reports : current database, application tables and their owners, lock
--           scheme, row counts, columns (type, null, identity, default),
--           defaults text, indexes and key columns, object permissions,
--           database users, and whether the runshore_app login exists.
-- Safety  : SELECT and PRINT only. No DDL, no DML, no grants. Runs inside
--           runshore_app through tools/client-apps/sybase-java/execute_sql.sh.
-- Note    : the executor runs isql with -b (no column headers), so each
--           result set is preceded by a PRINT line naming its columns.
-------------------------------------------------------------------------------

print '== 1. current database | login'
go
select db_name(), suser_name()
go

print '== 2. tables: name | owner | lock scheme | rows | created'
go
select o.name, user_name(o.uid), lockscheme(o.id), row_count(db_id(), o.id), o.crdate
from sysobjects o
where o.type = 'U'
order by o.name
go

print '== 3. columns: table | position | column | type | length | prec | scale | nullable | identity | default object'
go
select object_name(c.id), c.colid, c.name, t.name, c.length, c.prec, c.scale,
       case when (c.status & 8) = 8 then 'null' else 'not null' end,
       case when (c.status & 128) = 128 then 'identity' else '-' end,
       isnull(object_name(c.cdefault), '-')
from syscolumns c, systypes t, sysobjects o
where c.id = o.id
  and o.type = 'U'
  and c.usertype = t.usertype
order by object_name(c.id), c.colid
go

print '== 4. default definitions: table | column | text'
go
select object_name(c.id), c.name, m.text
from syscolumns c, syscomments m, sysobjects o
where c.id = o.id
  and o.type = 'U'
  and c.cdefault = m.id
  and c.cdefault != 0
order by object_name(c.id), c.colid
go

print '== 5. indexes: table | index | indid | unique | key 1 | key 2'
go
select object_name(i.id), i.name, i.indid,
       case when (i.status & 2) = 2 then 'unique' else 'non-unique' end,
       isnull(index_col(object_name(i.id), i.indid, 1, o.uid), '-'),
       isnull(index_col(object_name(i.id), i.indid, 2, o.uid), '-')
from sysindexes i, sysobjects o
where i.id = o.id
  and o.type = 'U'
  and i.indid between 1 and 254
order by object_name(i.id), i.indid
go

print '== 6. object permissions: table | grantee | action | protect type'
go
select object_name(p.id), user_name(p.uid), p.action, p.protecttype
from sysprotects p, sysobjects o
where p.id = o.id
  and o.type = 'U'
order by object_name(p.id), user_name(p.uid)
go

print '== 7. database users: name | uid | login'
go
select name, uid, isnull(suser_name(suid), '-')
from sysusers
where uid < 16384
order by uid
go

print '== 8. server login runshore_app: name | default database (no row = not created)'
go
select name, dbname
from master..syslogins
where name = 'runshore_app'
go
