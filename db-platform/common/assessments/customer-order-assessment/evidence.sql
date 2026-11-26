print '=================================================='
print ' POST-RECOVERY EVIDENCE'
print '=================================================='
go

print 'EXPECTED RECOVERED ORDERS'
go

select order_id
from customer_orders
where order_id in
(
5001,
5002,
5003,
9999
)
order by order_id
go

print 'POST-PITR ORDERS (MUST NOT EXIST)'
go

select order_id
from customer_orders
where order_id in
(
10000,
10001
)
order by order_id
go
