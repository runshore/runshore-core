insert customers values
(
    1,
    "Acme Ltd",
    "sales@acme.com",
    getdate()
)
go

insert customers values
(
    2,
    "Globex Ltd",
    "contact@globex.com",
    getdate()
)
go

insert customers values
(
    3,
    "Initech Ltd",
    "support@initech.com",
    getdate()
)
go

insert products values
(
    1001,
    "Laptop",
    1200.00
)
go

insert products values
(
    1002,
    "Monitor",
    350.00
)
go

insert products values
(
    1003,
    "Keyboard",
    80.00
)
go

insert customer_orders values
(
    5001,
    1,
    1200.00,
    getdate()
)
go

insert customer_orders values
(
    5002,
    2,
    350.00,
    getdate()
)
go

insert customer_orders values
(
    5003,
    3,
    80.00,
    getdate()
)
go
