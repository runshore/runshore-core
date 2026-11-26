-- tools/client-apps/sybase-java/sql/create_app_database.sql   (runs in master)
-- Same allocation as tools/create_database-spring.sh (8 Nov): runshore_app only, on its
-- own devices. deploy.sh runs this only after check_app_storage.sql reported APPDB=0.
-- Never touches assessmentdb or any other database.
use master
go
create database runshore_app
on runshore_app_data_dev = '500M'
log on runshore_app_log_dev = '200M'
go
print 'RUNSHORE_APP_CREATE_BATCH_COMPLETED'
go
