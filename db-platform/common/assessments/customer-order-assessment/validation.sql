print '=================================================='
print ' RECOVERY VALIDATION'
print '=================================================='
go

print 'BASELINE ORDER 5001 (MUST EXIST)'
go

select order_id,
       customer_id,
       order_total
from customer_orders
where order_id = 5001
go

print 'BASELINE ORDER 5002 (MUST EXIST)'
go

select order_id,
       customer_id,
       order_total
from customer_orders
where order_id = 5002
go

print 'BASELINE ORDER 5003 (MUST EXIST)'
go

select order_id,
       customer_id,
       order_total
from customer_orders
where order_id = 5003
go

print 'PITR MARKER 9999 (MUST EXIST)'
go

select order_id,
       customer_id,
       order_total
from customer_orders
where order_id = 9999
go

print 'POST PITR ORDER 10000 (MUST NOT EXIST)'
go

select order_id,
       customer_id,
       order_total
from customer_orders
where order_id = 10000
go

print 'POST PITR ORDER 10001 (MUST NOT EXIST)'
go

select order_id,
       customer_id,
       order_total
from customer_orders
where order_id = 10001
go
