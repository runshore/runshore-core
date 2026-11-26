print '=================================================='
print ' BASELINE'
print '=================================================='
go

select customer_id,
       customer_name
from customers
where customer_id = 1
go

select product_id,
       price
from products
where product_id = 1001
go

select order_id
from customer_orders
where order_id in
(
    5001,
    9999,
    10000,
    10001
)
go

