-------------------------------------------------------------------------------
-- tools/client-apps/sybase-java/sql/workload_login_write_test.sql
-- Run AS runshore_workload. Two parts, so a refused statement cannot affect
-- the result of another (ASE ends the open transaction when a statement is
-- refused for lack of permission):
--   Part 1 (allowed, one transaction, always rolled back):
--     INSERT into customer_orders -> INSERTED=1
--     UPDATE of that order        -> UPDATED=1
--     after ROLLBACK              -> LEFT_AFTER_ROLLBACK=0
--   Part 2 (must be refused; judged by ASE's refusal message):
--     DELETE from customer_orders (matches no row, so it could change nothing)
--     INSERT into customers (in a transaction rolled back if still open)
--       -> CUSTOMER_TEST_ROWS=0
--     CREATE TABLE
-- TRANCOUNT_AFTER_REFUSAL records how many transactions are open after a
-- refused statement (evidence of the ASE behaviour above).
-- The test order uses order_total 0.01 / 0.02, values the seed never uses.
-------------------------------------------------------------------------------
begin tran
go
insert into customer_orders (customer_id, order_total) values (1, 0.01)
go
select 'INSERTED=' + convert(varchar(10), count(*)) from customer_orders where customer_id = 1 and order_total = 0.01
go
update customer_orders set order_total = 0.02 where customer_id = 1 and order_total = 0.01
go
select 'UPDATED=' + convert(varchar(10), count(*)) from customer_orders where customer_id = 1 and order_total = 0.02
go
rollback tran
go
select 'LEFT_AFTER_ROLLBACK=' + convert(varchar(10), count(*)) from customer_orders where order_total in (0.01, 0.02)
go
begin tran
go
delete from customer_orders where order_id = -1
go
select 'TRANCOUNT_AFTER_REFUSAL=' + convert(varchar(5), @@trancount)
go
insert into customers (customer_id, customer_name) values (999999, 'runshore write test')
go
if @@trancount > 0 rollback tran
go
select 'CUSTOMER_TEST_ROWS=' + convert(varchar(10), count(*)) from customers where customer_id = 999999
go
create table runshore_workload_write_test (x int)
go
select 'WORKLOAD_WRITE_TEST_END'
go
