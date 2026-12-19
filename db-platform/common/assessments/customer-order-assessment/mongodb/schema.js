use("assessmentdb");

db.customer_orders.drop();

db.createCollection("customer_orders");

db.customer_orders.createIndex(
  { order_id: 1 },
  { unique: true }
);

print("Mongo schema complete");
