use assessmentdb
go

if object_id('customer_orders') is not null
begin
    drop table customer_orders
end
go

if object_id('products') is not null
begin
    drop table products
end
go

if object_id('customers') is not null
begin
    drop table customers
end
go

create table customers
(
    customer_id      integer        not null,
    customer_name    varchar(100)   not null,
    email_address    varchar(200)   null,
    created_at       datetime       null
)
go

create unique index ux_customers_customer_id
on customers(customer_id)
go

create table products
(
    product_id       integer        not null,
    product_name     varchar(100)   not null,
    price            numeric(12,2)  null
)
go

create unique index ux_products_product_id
on products(product_id)
go

create table customer_orders
(
    order_id         integer        not null,
    customer_id      integer        not null,
    order_total      numeric(12,2)  null,
    created_at       datetime       null
)
go

create unique index ux_customer_orders_order_id
on customer_orders(order_id)
go
