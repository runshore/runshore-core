use("assessmentdb");

db.customer_orders.deleteMany({});

db.customer_orders.insertMany([
{
    order_id: 5001,
    customer_name: "Acme Ltd",
    order_total: 1200.00,
    created_at: new Date()
},
{
    order_id: 5002,
    customer_name: "Globex Ltd",
    order_total: 350.00,
    created_at: new Date()
},
{
    order_id: 5003,
    customer_name: "Initech Ltd",
    order_total: 80.00,
    created_at: new Date()
}
]);

db.customer_orders.createIndex(
    { order_id: 1 },
    { unique: true }
);

print("Mongo seed complete");
