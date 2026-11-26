use("assessmentdb");

db.customer_orders.insertOne(
{
    order_id: 9999,
    customer_name: "PITR-MARKER",
    order_total: 9999.99,
    created_at: new Date()
}
);

print("Mongo PITR marker inserted");
