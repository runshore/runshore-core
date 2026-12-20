insert customer_orders
(
    order_id,
    customer_name,
    order_total,
    created_at
)
values
(
    9001,
    'WORKLOAD-CUSTOMER',
    99.99,
    getdate()
)
go

update customer_orders
set order_total = order_total + 1.00
where order_id = 9001
go

select *
from customer_orders
where order_id = 9001
go
