use("assessmentdb");

db.customer_orders.deleteMany({
    order_id: { $gte: 5001 }
});

print("Logical corruption simulated");
