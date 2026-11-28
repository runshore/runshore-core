package uk.co.runshore.sybase;

import java.util.List;
import java.util.Map;

import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/**
 * Read-only database checks and Customer Orders retrieval for runshore_app.
 *
 * The web application logs in as runshore_app, which holds SELECT only.
 * It never modifies data and never touches assessmentdb. Orders are written
 * only by the separate Customer Orders workload (CustomerOrderWorkload,
 * login runshore_workload).
 */
@RestController
@RequestMapping("/api")
public class CustomerOrderController {

    /** Upper bound for /api/orders/recent, so a request cannot ask for an unbounded result. */
    private static final int MAX_RECENT = 100;

    private final JdbcTemplate jdbc;

    public CustomerOrderController(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    /**
     * Verify that the application can execute a query against SAP ASE.
     */
    @GetMapping("/health")
    public ResponseEntity<Map<String, Object>> health() {
        try {
            Integer result = jdbc.queryForObject("SELECT 1", Integer.class);

            return ResponseEntity.ok(Map.of(
                "application", "RunShore Sybase Customer Orders",
                "status", "UP",
                "database", "connected",
                "queryResult", result
            ));
        } catch (Exception exception) {
            return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE)
                .body(Map.of(
                    "application", "RunShore Sybase Customer Orders",
                    "status", "DOWN",
                    "database", "unavailable"
                ));
        }
    }

    /**
     * Retrieve every Customer Orders record (unchanged; kept for existing users).
     */
    @GetMapping("/orders")
    public List<Map<String, Object>> orders() {
        // Use the actual RunShore Customer Orders schema.
        // The application reads order data only; it does not modify records.
        return jdbc.queryForList(
            "SELECT co.order_id, " +
            "co.customer_id, " +
            "c.customer_name, " +
            "co.order_total, " +
            "co.created_at " +
            "FROM customer_orders co " +
            "LEFT JOIN customers c ON c.customer_id = co.customer_id " +
            "ORDER BY co.created_at, co.order_id"
        );
    }

    /**
     * Order count and total value, computed by ASE (one row, however many
     * orders exist). The homepage uses this instead of loading every order.
     */
    @GetMapping("/summary")
    public Map<String, Object> summary() {
        try {
            Map<String, Object> row = jdbc.queryForMap(
                "SELECT COUNT(*) AS order_count, " +
                "ISNULL(SUM(order_total), 0) AS order_value " +
                "FROM customer_orders"
            );
            return Map.of(
                "ready", true,
                "order_count", row.get("order_count"),
                "order_value", row.get("order_value")
            );
        } catch (DataAccessException notReady) {
            // During deploy.sh the app starts before the tables and grants
            // exist: report an empty, not-ready view instead of an error.
            return Map.of("ready", false, "order_count", 0, "order_value", 0);
        }
    }

    /**
     * The newest orders first, at most {@value #MAX_RECENT}.
     * ASE does not accept a parameter in TOP, so the validated integer is
     * placed in the statement text; it can only be a number from 1 to 100.
     */
    @GetMapping("/orders/recent")
    public List<Map<String, Object>> recentOrders(
            @RequestParam(name = "limit", defaultValue = "20") int limit) {
        int rows = Math.max(1, Math.min(limit, MAX_RECENT));
        try {
            return jdbc.queryForList(
            "SELECT TOP " + rows + " co.order_id, " +
            "co.customer_id, " +
            "c.customer_name, " +
            "co.order_total, " +
            "co.created_at " +
            "FROM customer_orders co " +
            "LEFT JOIN customers c ON c.customer_id = co.customer_id " +
            "ORDER BY co.order_id DESC"
            );
        } catch (DataAccessException notReady) {
            return List.of();   // tables or grants not there yet (deploy in progress)
        }
    }
}
