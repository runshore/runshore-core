use("assessmentdb");

function check(orderId, expectedPresent) {

    var found =
        db.customer_orders.countDocuments(
            { order_id: orderId }
        ) > 0;

    var expected;
    var actual;
    var status;

    if (expectedPresent) {
        expected = "Present";
    } else {
        expected = "Absent";
    }

    if (found) {
        actual = "Present";
    } else {
        actual = "Absent";
    }

    if (found === expectedPresent) {
        status = "PASS";
    } else {
        status = "FAIL";
    }

    return {
        orderId: orderId,
        expected: expected,
        actual: actual,
        status: status
    };
}

var results = [];

results.push(check(5001, true));
results.push(check(5002, true));
results.push(check(5003, true));
results.push(check(9999, true));
results.push(check(10000, false));

var overall = "PASS";

for (var i = 0; i < results.length; i++) {

    if (results[i].status !== "PASS") {
        overall = "FAIL";
        break;
    }
}

print("");
print("==================================================");
print(" CUSTOMER ORDER PITR SCOREBOARD");
print("==================================================");
print("");
print("Platform   : MongoDB");
print("Assessment : customer-order-assessment");
print("");
print("Order    Expected   Actual      Status");
print("-----    --------   ----------  ------");

for (var i = 0; i < results.length; i++) {

    var r = results[i];

    print(
        String(r.orderId).padEnd(9) +
        r.expected.padEnd(11) +
        r.actual.padEnd(12) +
        r.status
    );
}

print("");
print("==================================================");
print(" ASSESSMENT RESULT : " + overall);
print("==================================================");
print("");
