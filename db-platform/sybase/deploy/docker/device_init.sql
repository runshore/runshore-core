use master
go

-------------------------------------------------------------------------------
-- ASSESSMENT DATA DEVICE
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysdevices
    where name = 'data_dev'
)
begin
    print 'Creating data_dev'

    disk init
        name = 'data_dev',
        physname = '/sybase/data/data_dev.dat',
        size = '512M'
end
else
begin
    print 'data_dev already exists'
end
go

-------------------------------------------------------------------------------
-- ASSESSMENT LOG DEVICE
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysdevices
    where name = 'log_dev'
)
begin
    print 'Creating log_dev'

    disk init
        name = 'log_dev',
        physname = '/sybase/log/log_dev.dat',
        size = '256M'
end
else
begin
    print 'log_dev already exists'
end
go

-------------------------------------------------------------------------------
-- TEMPDB DATA DEVICE
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysdevices
    where name = 'tempdb_data_dev'
)
begin
    print 'Creating tempdb_data_dev'

    disk init
        name = 'tempdb_data_dev',
        physname = '/sybase/temp/tempdb_data.dat',
        size = '256M'
end
else
begin
    print 'tempdb_data_dev already exists'
end
go

-------------------------------------------------------------------------------
-- TEMPDB LOG DEVICE
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysdevices
    where name = 'tempdb_log_dev'
)
begin
    print 'Creating tempdb_log_dev'

    disk init
        name = 'tempdb_log_dev',
        physname = '/sybase/temp/tempdb_log.dat',
        size = '128M'
end
else
begin
    print 'tempdb_log_dev already exists'
end
go

-------------------------------------------------------------------------------
-- EXTEND TEMPDB DATA
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('tempdb')
      and u.vdevno = d.vdevno
      and d.name = 'tempdb_data_dev'
)
begin
    print 'Extending tempdb DATA'

    alter database tempdb
        on tempdb_data_dev = '200M'
end
else
begin
    print 'tempdb DATA already configured on tempdb_data_dev'
end
go

-------------------------------------------------------------------------------
-- EXTEND TEMPDB LOG
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('tempdb')
      and u.vdevno = d.vdevno
      and d.name = 'tempdb_log_dev'
)
begin
    print 'Extending tempdb LOG'

    alter database tempdb
        log on tempdb_log_dev = '100M'
end
else
begin
    print 'tempdb LOG already configured on tempdb_log_dev'
end
go

-------------------------------------------------------------------------------
-- VALIDATION
-------------------------------------------------------------------------------

print 'ASE DEVICE CONFIGURATION'
go

sp_helpdevice
go

sp_helpdb tempdb
go
