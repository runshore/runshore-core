package uk.co.runshore.sybase;

import java.io.BufferedWriter;
import java.io.IOException;
import java.io.Writer;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Properties;
import java.util.concurrent.ThreadLocalRandom;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.SpringApplication;
import org.springframework.context.ApplicationContext;
import org.springframework.context.SmartLifecycle;
import org.springframework.context.annotation.Profile;
import org.springframework.jdbc.core.ConnectionCallback;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Customer Orders workload for SAP ASE (runshore_app), modelled on the Django
 * Customer Order workload (run_customer_order_workload.py) and adapted to this
 * schema (no order_number or status column, identity order_id).
 *
 * Runs only with the Spring profile "workload", as its OWN process from the
 * same JAR, without a web server, logged in as runshore_workload (SELECT on the
 * three tables, INSERT/UPDATE on customer_orders only). It is started and
 * stopped by tools/client-apps/runshore_apps.sh, never by the web application.
 *
 * One cycle = one explicit transaction (TransactionTemplate), parameterised SQL:
 *   1. look up a seeded customer and product
 *   2. read the 20 newest orders and the order count / total (aggregate)
 *   3. insert an order (product price x quantity 1-3) and read back its
 *      identity order_id in the SAME parameterised batch ("INSERT ...
 *      SELECT @@identity"): jConnect may run a parameterised statement as a
 *      lightweight procedure, and @@identity set inside it is not visible to a
 *      separate later statement (first smoke test, 9 Nov). Then read the order
 *      back by that id and verify it
 *   4. update it (5% discount) and verify the update
 *   5. COMMIT; every rollback-every-th cycle is ROLLED BACK on purpose and
 *      then checked to be absent.
 *
 * Bounded: stops by itself after max-cycles cycles or max-minutes minutes,
 * whichever comes first; at most 2 workers (the workload's own pool has 2
 * connections; the web application keeps its own pool of 3). After 10 failed
 * cycles in a row it stops with state FAILED.
 *
 * Graceful stop: SIGTERM -> Spring closes the context -> stop() asks the
 * workers to stop and waits up to 25 s, so a cycle in flight commits or rolls
 * back completely before the connection pool is closed.
 *
 * Evidence: one line per event in runshore.workload.evidence-file
 * ("<time> WORKLOAD key=value ...") and the current state in
 * runshore.workload.status-file (properties: state, pid, counters, rates),
 * read by GET /api/workload and by runshore_apps.sh workload-status.
 * Workload orders are not tagged (no schema change); they are identified by
 * time and by the evidence file. Nothing is ever deleted.
 */
@Component
@Profile("workload")
public class CustomerOrderWorkload implements SmartLifecycle {

    private static final Logger LOG = LoggerFactory.getLogger(CustomerOrderWorkload.class);
    private static final int MAX_CONSECUTIVE_FAILURES = 10;
    private static final BigDecimal DISCOUNT = new BigDecimal("0.95");

    private final JdbcTemplate jdbc;
    private final TransactionTemplate tx;
    private final ApplicationContext context;
    private final int workers;
    private final long pauseMs;
    private final long maxCycles;
    private final long maxMinutes;
    private final long rollbackEvery;
    private final Path statusFile;
    private final Path evidenceFile;

    private final AtomicBoolean stopRequested = new AtomicBoolean(false);
    private final AtomicBoolean lifecycleStopping = new AtomicBoolean(false);
    private final AtomicBoolean finalWritten = new AtomicBoolean(false);
    private final AtomicLong claimed = new AtomicLong();
    private final AtomicLong cycles = new AtomicLong();
    private final AtomicLong commits = new AtomicLong();
    private final AtomicLong rollbacks = new AtomicLong();
    private final AtomicLong failures = new AtomicLong();
    private final AtomicLong operations = new AtomicLong();
    private final AtomicLong consecutiveFailures = new AtomicLong();
    private final AtomicReference<String> lastError = new AtomicReference<>("");
    private final AtomicReference<String> finalState = new AtomicReference<>("FINISHED");
    private final List<Thread> workerThreads = new ArrayList<>();
    private final Object fileLock = new Object();

    private volatile boolean running;
    private volatile Instant startedAt;
    private volatile Instant deadline;
    private volatile long lastStatusWrite;
    private List<Integer> customerIds = List.of();
    private List<Integer> productIds = List.of();
    private BufferedWriter evidence;

    public CustomerOrderWorkload(
            JdbcTemplate jdbc,
            PlatformTransactionManager transactionManager,
            ApplicationContext context,
            @Value("${runshore.workload.workers:1}") int workers,
            @Value("${runshore.workload.pause-ms:1000}") long pauseMs,
            @Value("${runshore.workload.max-cycles:600}") long maxCycles,
            @Value("${runshore.workload.max-minutes:10}") long maxMinutes,
            @Value("${runshore.workload.rollback-every:10}") long rollbackEvery,
            @Value("${runshore.workload.status-file:${user.home}/.runshore-apps/sybasejava-workload.status}") String statusFile,
            @Value("${runshore.workload.evidence-file:${user.home}/.runshore-apps/sybasejava-workload.log}") String evidenceFile) {
        this.jdbc = jdbc;
        this.tx = new TransactionTemplate(transactionManager);
        this.context = context;
        this.workers = workers;
        this.pauseMs = pauseMs;
        this.maxCycles = maxCycles;
        this.maxMinutes = maxMinutes;
        this.rollbackEvery = rollbackEvery;
        this.statusFile = Path.of(statusFile);
        this.evidenceFile = Path.of(evidenceFile);
    }

    // ------------------------------------------------------------------ lifecycle

    @Override
    public void start() {
        // Validate the bounds before touching the database.
        if (workers < 1 || workers > 2) throw new IllegalArgumentException("runshore.workload.workers must be 1 or 2");
        if (pauseMs < 0) throw new IllegalArgumentException("runshore.workload.pause-ms cannot be negative");
        if (maxCycles < 1) throw new IllegalArgumentException("runshore.workload.max-cycles must be at least 1");
        if (maxMinutes < 1 || maxMinutes > 120) throw new IllegalArgumentException("runshore.workload.max-minutes must be 1-120");
        if (rollbackEvery < 0) throw new IllegalArgumentException("runshore.workload.rollback-every cannot be negative");

        startedAt = Instant.now();
        deadline = startedAt.plus(Duration.ofMinutes(maxMinutes));
        openEvidence();
        writeStatus("STARTING");

        // The workload only uses the seeded reference data; it never creates customers or products.
        customerIds = jdbc.queryForList("SELECT customer_id FROM customers ORDER BY customer_id", Integer.class);
        productIds = jdbc.queryForList("SELECT product_id FROM products ORDER BY product_id", Integer.class);
        operations.addAndGet(2);
        if (customerIds.isEmpty() || productIds.isEmpty()) {
            finalState.set("FAILED");
            lastError.set("no seeded customers or products in runshore_app");
            writeFinal();
            throw new IllegalStateException("No seeded customers or products: run the seed step first.");
        }

        evidence("start pid=" + ProcessHandle.current().pid() + " workers=" + workers + " pause_ms=" + pauseMs
            + " max_cycles=" + maxCycles + " max_minutes=" + maxMinutes + " rollback_every=" + rollbackEvery
            + " customers=" + customerIds.size() + " products=" + productIds.size());
        running = true;
        writeStatus("RUNNING");

        for (int i = 1; i <= workers; i++) {
            Thread t = new Thread(this::workerLoop, "workload-" + i);
            workerThreads.add(t);
            t.start();
        }
        Thread finisher = new Thread(this::finishWhenDone, "workload-finisher");
        finisher.start();
    }

    /** Called by Spring when the context closes (SIGTERM, or our own exit). */
    @Override
    public void stop() {
        lifecycleStopping.set(true);
        // Only a stop from outside (SIGTERM) changes the state; when the workload
        // finished by itself the final state (FINISHED/FAILED) is already written.
        if (!finalWritten.get() && running && stopRequested.compareAndSet(false, true)) {
            finalState.set("STOPPED");
            writeStatus("STOPPING");
            evidence("stop requested; waiting for the cycle in flight");
        }
        joinWorkers(Duration.ofSeconds(25));
        writeFinal();
        running = false;
    }

    @Override
    public boolean isRunning() {
        return running;
    }

    @Override
    public int getPhase() {
        // Stop before anything with a lower phase (e.g. the DataSource) is closed.
        return Integer.MAX_VALUE;
    }

    // ------------------------------------------------------------------ work

    private void workerLoop() {
        while (!stopRequested.get()) {
            if (Instant.now().isAfter(deadline)) break;
            long n = claimed.incrementAndGet();
            if (n > maxCycles) break;
            boolean rollback = rollbackEvery > 0 && n % rollbackEvery == 0;
            runCycle(n, rollback);
            if (consecutiveFailures.get() >= MAX_CONSECUTIVE_FAILURES) {
                finalState.set("FAILED");
                evidence("stopping: " + MAX_CONSECUTIVE_FAILURES + " failed cycles in a row");
                stopRequested.set(true);
                break;
            }
            maybeWriteStatus();
            sleepPause();
        }
    }

    private void runCycle(long n, boolean rollback) {
        long started = System.nanoTime();
        AtomicLong ops = new AtomicLong();
        try {
            Long orderId = tx.execute(status -> {
                ThreadLocalRandom rnd = ThreadLocalRandom.current();
                int customerId = customerIds.get(rnd.nextInt(customerIds.size()));
                int productId = productIds.get(rnd.nextInt(productIds.size()));

                // 1. customer and product lookups
                jdbc.queryForObject("SELECT customer_name FROM customers WHERE customer_id = ?", String.class, customerId);
                BigDecimal price = jdbc.queryForObject("SELECT price FROM products WHERE product_id = ?", BigDecimal.class, productId);
                ops.addAndGet(2);
                if (price == null) throw new IllegalStateException("product " + productId + " has no price");

                // 2. order retrieval and aggregate
                jdbc.queryForList("SELECT TOP 20 order_id, customer_id, order_total, created_at FROM customer_orders ORDER BY order_id DESC");
                jdbc.queryForMap("SELECT COUNT(*) AS order_count, ISNULL(SUM(order_total), 0) AS order_value FROM customer_orders");
                ops.addAndGet(2);

                // 3. insert and get the generated order_id in the same batch
                int quantity = 1 + rnd.nextInt(3);
                BigDecimal total = price.multiply(BigDecimal.valueOf(quantity)).setScale(2, RoundingMode.HALF_UP);
                long id = insertOrder(customerId, total);
                ops.addAndGet(2);
                BigDecimal readBack = jdbc.queryForObject("SELECT order_total FROM customer_orders WHERE order_id = ?", BigDecimal.class, id);
                ops.incrementAndGet();
                if (readBack == null || readBack.compareTo(total) != 0) {
                    throw new IllegalStateException("order " + id + " read back " + readBack + ", expected " + total);
                }

                // 4. update and verify
                BigDecimal discounted = total.multiply(DISCOUNT).setScale(2, RoundingMode.HALF_UP);
                int updated = jdbc.update("UPDATE customer_orders SET order_total = ? WHERE order_id = ?", discounted, id);
                BigDecimal afterUpdate = jdbc.queryForObject("SELECT order_total FROM customer_orders WHERE order_id = ?", BigDecimal.class, id);
                ops.addAndGet(2);
                if (updated != 1 || afterUpdate == null || afterUpdate.compareTo(discounted) != 0) {
                    throw new IllegalStateException("order " + id + " update not verified");
                }

                // 5. deliberate rollback on every rollback-every-th cycle
                if (rollback) status.setRollbackOnly();
                return id;
            });

            if (rollback) {
                Integer left = jdbc.queryForObject("SELECT COUNT(*) FROM customer_orders WHERE order_id = ?", Integer.class, orderId);
                ops.incrementAndGet();
                if (left == null || left != 0) throw new IllegalStateException("rolled-back order " + orderId + " is still present");
                rollbacks.incrementAndGet();
                evidence("cycle=" + n + " result=ROLLBACK order_id=" + orderId + " verified_absent=true ms=" + ms(started));
            } else {
                commits.incrementAndGet();
                if (n % 10 == 0 || n == 1) evidence("cycle=" + n + " result=COMMIT order_id=" + orderId + " ms=" + ms(started));
            }
            consecutiveFailures.set(0);
        } catch (Exception exception) {
            // The TransactionTemplate has already rolled the transaction back.
            failures.incrementAndGet();
            consecutiveFailures.incrementAndGet();
            String message = String.valueOf(exception.getMessage()).replaceAll("\\s+", " ");
            lastError.set(message.length() > 300 ? message.substring(0, 300) : message);
            evidence("cycle=" + n + " result=FAILED error=" + lastError.get());
            LOG.warn("WORKLOAD cycle {} failed: {}", n, lastError.get());
        } finally {
            operations.addAndGet(ops.get());
            cycles.incrementAndGet();
        }
    }

    /**
     * INSERT one order and return its identity order_id, using ONE
     * parameterised batch so the INSERT and SELECT @@identity run in the same
     * scope. Runs on the transaction's own connection (JdbcTemplate.execute
     * with a ConnectionCallback joins the current transaction). The results
     * are walked in order: one update count (must be 1), then one result set
     * with the id.
     */
    private long insertOrder(int customerId, BigDecimal total) {
        Long id = jdbc.execute((ConnectionCallback<Long>) (Connection con) -> {
            try (PreparedStatement ps = con.prepareStatement(
                    "INSERT INTO customer_orders (customer_id, order_total) VALUES (?, ?) "
                    + "SELECT @@identity AS order_id")) {
                ps.setInt(1, customerId);
                ps.setBigDecimal(2, total);
                boolean isResultSet = ps.execute();
                int inserted = -1;
                Long found = null;
                while (true) {
                    if (isResultSet) {
                        try (ResultSet rs = ps.getResultSet()) {
                            if (rs.next()) found = rs.getBigDecimal(1).longValue();
                        }
                    } else {
                        int count = ps.getUpdateCount();
                        if (count == -1) break;            // no more results
                        if (inserted == -1) inserted = count;
                    }
                    isResultSet = ps.getMoreResults();
                }
                if (inserted != 1) throw new SQLException("INSERT affected " + inserted + " rows, expected 1");
                return found;
            }
        });
        if (id == null || id <= 0) throw new IllegalStateException("no identity value returned with the insert");
        return id;
    }

    private void finishWhenDone() {
        joinWorkers(null);
        if (lifecycleStopping.get()) {
            return;                       // SIGTERM path: stop() writes the final state
        }
        writeFinal();
        int code = "FAILED".equals(finalState.get()) ? 2 : 0;
        System.exit(SpringApplication.exit(context, () -> code));
    }

    // ------------------------------------------------------------------ helpers

    private void joinWorkers(Duration timeout) {
        long until = timeout == null ? Long.MAX_VALUE : System.nanoTime() + timeout.toNanos();
        for (Thread t : workerThreads) {
            try {
                long left = until == Long.MAX_VALUE ? 0 : Math.max(1, (until - System.nanoTime()) / 1_000_000);
                if (Thread.currentThread() != t) t.join(left);
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
                return;
            }
        }
    }

    private void sleepPause() {
        long until = System.currentTimeMillis() + pauseMs;
        while (!stopRequested.get() && System.currentTimeMillis() < until) {
            try {
                Thread.sleep(Math.min(200, Math.max(1, until - System.currentTimeMillis())));
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
                return;
            }
        }
    }

    private static long ms(long startedNanos) {
        return (System.nanoTime() - startedNanos) / 1_000_000;
    }

    private void maybeWriteStatus() {
        long now = System.currentTimeMillis();
        if (now - lastStatusWrite >= 2000) writeStatus(stopRequested.get() ? "STOPPING" : "RUNNING");
    }

    private void writeFinal() {
        if (!finalWritten.compareAndSet(false, true)) return;
        writeStatus(finalState.get());
        evidence("end state=" + finalState.get() + " cycles=" + cycles.get() + " commits=" + commits.get()
            + " rollbacks=" + rollbacks.get() + " failed=" + failures.get() + " operations=" + operations.get()
            + " elapsed_s=" + elapsedSeconds());
        synchronized (fileLock) {
            try {
                if (evidence != null) evidence.close();
            } catch (IOException ignored) {
                // evidence is best effort; the status file carries the result
            }
            evidence = null;
        }
    }

    private double elapsedSeconds() {
        Instant start = startedAt;
        return start == null ? 0 : Math.max(0.001, Duration.between(start, Instant.now()).toMillis() / 1000.0);
    }

    /** Atomic write (temporary file + rename) so readers never see half a file. */
    private void writeStatus(String state) {
        synchronized (fileLock) {
            lastStatusWrite = System.currentTimeMillis();
            double elapsed = elapsedSeconds();
            Properties p = new Properties();
            p.setProperty("state", state);
            p.setProperty("pid", String.valueOf(ProcessHandle.current().pid()));
            p.setProperty("started_at", String.valueOf(startedAt));
            p.setProperty("updated_at", Instant.now().toString());
            p.setProperty("elapsed_s", String.format("%.1f", elapsed));
            p.setProperty("cycles", String.valueOf(cycles.get()));
            p.setProperty("commits", String.valueOf(commits.get()));
            p.setProperty("rollbacks", String.valueOf(rollbacks.get()));
            p.setProperty("failures", String.valueOf(failures.get()));
            p.setProperty("operations", String.valueOf(operations.get()));
            p.setProperty("tx_per_sec", String.format("%.2f", (commits.get() + rollbacks.get()) / Math.max(elapsed, 0.001)));
            p.setProperty("ops_per_sec", String.format("%.2f", operations.get() / Math.max(elapsed, 0.001)));
            p.setProperty("workers", String.valueOf(workers));
            p.setProperty("pause_ms", String.valueOf(pauseMs));
            p.setProperty("max_cycles", String.valueOf(maxCycles));
            p.setProperty("max_minutes", String.valueOf(maxMinutes));
            p.setProperty("rollback_every", String.valueOf(rollbackEvery));
            p.setProperty("last_error", lastError.get());
            p.setProperty("evidence", evidenceFile.toString());
            try {
                Files.createDirectories(statusFile.toAbsolutePath().getParent());
                Path tmp = statusFile.resolveSibling(statusFile.getFileName() + ".tmp");
                try (Writer w = Files.newBufferedWriter(tmp, StandardCharsets.UTF_8)) {
                    p.store(w, "RunShore Customer Orders workload status (written by the workload process)");
                }
                Files.move(tmp, statusFile, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
            } catch (IOException exception) {
                LOG.warn("WORKLOAD could not write status file {}: {}", statusFile, exception.getMessage());
            }
        }
    }

    private void openEvidence() {
        synchronized (fileLock) {
            try {
                Files.createDirectories(evidenceFile.toAbsolutePath().getParent());
                evidence = Files.newBufferedWriter(evidenceFile, StandardCharsets.UTF_8,
                    StandardOpenOption.CREATE, StandardOpenOption.APPEND);
            } catch (IOException exception) {
                LOG.warn("WORKLOAD could not open evidence file {}: {}", evidenceFile, exception.getMessage());
                evidence = null;
            }
        }
    }

    private void evidence(String line) {
        String text = Instant.now() + " WORKLOAD " + line;
        LOG.info(text);
        synchronized (fileLock) {
            if (evidence == null) return;
            try {
                evidence.write(text);
                evidence.newLine();
                evidence.flush();
            } catch (IOException ignored) {
                // best effort; the application log has the same line
            }
        }
    }
}
