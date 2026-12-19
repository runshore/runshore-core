use("assessmentdb");

db.customer_orders.insertMany([
{
    order_id: 10000,
    customer_name: "POST-PITR-ORDER-1",
    order_total: 10000.00,
    created_at: new Date()
},
{
    order_id: 10001,
    customer_name: "POST-PITR-ORDER-2",
    order_total: 10001.00,
    created_at: new Date()
}
]);

print("Mongo post-PITR activity complete");
