update customers
set customer_name = 'CORRUPTED CUSTOMER'
where customer_id = 1
go

delete customer_orders
where order_id = 5001
go
