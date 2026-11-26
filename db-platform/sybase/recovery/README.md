# Recovery Dataset

Database:
recovery_test

Tables:
customers
products
customer_orders

Baseline:

customers      1000
products        100
orders       10000

Post Backup Activity:

customers      +100
orders       +1000

Validation:

customers      1100
products        100
orders       11000
