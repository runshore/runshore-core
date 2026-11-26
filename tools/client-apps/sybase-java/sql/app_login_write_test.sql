-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/app_login_write_test.sql
-- Run AS the runshore_app login. Every statement here MUST be refused:
--   insert / update / delete  -> "<OP> permission denied on object customers"
--   create table              -> CREATE TABLE permission denied
--   (ASE 16.1 reports Msg 10330 / 10331; older releases Msg 229 / 262)
-- The DML runs inside a transaction that is always rolled back, so even a
-- wrongly granted permission cannot leave a change behind.
-------------------------------------------------------------------------------
begin tran
go
insert into customers (customer_id, customer_name) values (999999, 'runshore write test')
go
update customers set customer_name = customer_name where customer_id = 1
go
delete from customers where customer_id = 999999
go
rollback tran
go
create table runshore_write_test (x int)
go
select 'APP_WRITE_TEST_END'
go
