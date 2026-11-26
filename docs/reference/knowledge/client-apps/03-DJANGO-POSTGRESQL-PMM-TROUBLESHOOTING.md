# Django Customer Orders + RunShore PostgreSQL/CNPG + PMM — Troubleshooting and Solutions

**Tags:** `django` `postgresql` `cnpg` `pmm` `qan` `pg_stat_statements` `customer-orders` `workload` `5433` `8001`  
**Evidence window:** 4–6 November 2026

## 1. Working design

- Django project location observed after setup: `tools/client-apps/django/application/`.
- Python virtual environment: `tools/client-apps/django/application/venv/`.
- Django project file: `manage.py`.
- Django app: `customer_orders`.
- Django local endpoint: `http://127.0.0.1:8001/admin/`.
- PostgreSQL: CloudNativePG cluster `platform-postgres`, namespace `postgres`.
- Application database: `django`.
- Application role: `django`.
- Mac-side port-forward: `127.0.0.1:5433` → `platform-postgres-rw:5432`.
- PostgreSQL primary pod observed: `platform-postgres-1` (primary at the time of the query).
- PMM Server pod: `pmm-0`, namespace `pmm`.

The setup script discovers the CNPG primary using labels rather than assuming a permanent primary pod name. It creates or reuses application credentials in `application/.env`, protects that file with mode `600`, generates a PostgreSQL SCRAM-SHA-256 verifier, prepares the role/database, starts a keeper-managed port-forward, applies migrations, creates the Django administrator if absent and checks the admin login endpoint.

## 2. Problem: Django project/environment may not exist yet

An earlier application inventory noted that no Django project/`manage.py` existed at that point. The project was subsequently created under `tools/client-apps/django/application`, with a dedicated venv and management command.

**Solution:** check the current application directory before assuming the project is absent. Use the current setup script in the `django/setup/` area where present. Verify `manage.py`, `core/settings.py`, the venv Python, Django and psycopg imports. Do not recreate a project over an existing application.

## 3. Problem: Django cannot connect to PostgreSQL after a pod/primary change

**Cause pattern:** Django runs on macOS; PostgreSQL runs inside Minikube. The Mac application must connect through a local port-forward. A transient direct pod IP is not a stable application endpoint.

**Solution:** forward `127.0.0.1:5433` to the CNPG read/write service `platform-postgres-rw` on port 5432, using `platform/lib/keep_forwarding.sh`. The service routes to the current primary. Do not start an unmanaged second forward if port 5433 is already held by the expected RunShore process.

Checks:

```bash
kubectl --context minikube get cluster -n postgres platform-postgres
kubectl --context minikube get pods -n postgres -o wide
kubectl --context minikube get svc -n postgres platform-postgres-rw
lsof -nP -iTCP:5433 -sTCP:LISTEN
```

If the port is already held by another process, identify the process first. The setup script is designed to leave an unrelated process alone.

## 4. Problem: application credentials/settings must survive reruns

**Solution:** create `application/.env` only when absent. Store `DJANGO_DB_PASSWORD`, `DJANGO_ADMIN_PASSWORD`, and `DJANGO_SECRET_KEY` there. Reuse existing values, protect with mode `600`, and do not print secrets. The database password is converted to a SCRAM-SHA-256 verifier before it is sent in the SQL that configures the PostgreSQL role.

The settings use Django's PostgreSQL backend and the Mac-side forward (`127.0.0.1:5433`). Keep the database user separate from PostgreSQL's superuser account.

Do not overwrite `SECRET_KEY` or passwords as a first-line troubleshooting step. If a setting change is necessary, back up both `.env` and `core/settings.py` first.

## 5. Problem: seed workload did not find its customer

The first workload implementation queried the wrong seed email (`alice@example.com`). The actual seed record is:

- Customer: `Alice Williams`
- Email: `alice.williams@example.test`
- Product SKU: `RS-KEY-001`
- Product: `Wireless Keyboard`
- Seeded order count: 4 (alongside 3 customers and 4 products)

**Solution:** use the exact seeded email `alice.williams@example.test` and SKU `RS-KEY-001`. If the workload reports that the seed customer/product is missing, inspect the actual database records and run the seed command only if required. Do not silently change the email or create a second customer.

## 6. Problem: repeated committed workload run failed with a duplicate order number

**Observed failure:** a prior committed run created workload order IDs beginning `RS-WORKLOAD-000001`. A later committed run restarted numbering at 000001 and hit a unique-key/duplicate-key error on the first insert.

**Cause:** the earlier implementation restarted its sequence for each execution while committed rows remained in the database.

**Solution implemented:**

- In `--commit` mode, delete only rows whose `order_number` begins `RS-WORKLOAD-` before creating a replacement run.
- Preserve seeded orders and all ordinary customer orders.
- In default rollback mode, preserve committed workload rows.
- Find the next available numeric suffix so rollback-mode executions do not collide with committed workload IDs.
- Verify final order counts after the run.

The cleanup is scoped to the workload prefix. Do not broaden it to all customer orders or clear the whole table.

Command examples:

```bash
# Committed mode: replaces only prior RS-WORKLOAD-* records.
python manage.py run_customer_order_workload --cycles 1000 --pause 0.25 --commit

# Default mode: executes database workload operations and rolls back each cycle.
python manage.py run_customer_order_workload --cycles 100 --pause 0.25
```

**Important:** inspect the current management command before applying a fix; this patch was validated in the user's repository. The code and paths can evolve.

## 7. Problem: two workload processes could overlap

**Risk:** concurrent committed executions could delete or collide with one another's workload rows.

**Solution implemented:** the management command takes a PostgreSQL session-level advisory lock before executing the workload. It uses `pg_try_advisory_lock`; if another process owns the lock, the second command fails with:

`WORKLOAD ALREADY RUNNING. No data was changed. Retry after the other workload finishes.`

The lock is released in a `finally` block on the same connection. If the connection is lost, PostgreSQL releases session locks when that database session terminates.

**Verification recorded:** the concurrency test started one rollback workload; a second process was rejected with the above error; the first completed 10/10 cycles and printed `PASS`. The output confirmed the second process made no database changes.

**Caveat:** the recorded test establishes concurrent-run rejection. It did not separately show a third process starting after the first completed; if lock-release behaviour is specifically questioned, run a fresh short workload after the first has exited or inspect `pg_locks`.

## 8. Problem: user expected PMM registration to be removed when workload becomes IDLE

**Clarification:** workload execution and PMM service registration are separate lifecycle states.

- Workload finishes → `WORKLOADIDLE` and the PostgreSQL advisory lock is released.
- PMM PostgreSQL service remains registered → `REGISTRATIONTRUE`.
- Only an explicit Unregister action removes the PostgreSQL service from PMM.

Do not unregister PMM when a workload finishes. Continuous monitoring should remain active after the application workload becomes idle. A blank UI pipeline field is a separate UI/status issue; it is not proof that the database or PMM registration stopped.

## 9. Problem: PMM QAN did not show the Django SQL statements

**Initial evidence:** PMM showed PostgreSQL monitoring/metadata activity, but Query Analytics did not initially show the expected Django statements.

PostgreSQL itself had recorded the Django workload in `pg_stat_statements`. A query against the `django` database returned many statements, including:

| Statement family | Calls observed |
|---|---:|
| `SELECT` from `customer_orders` | 7,603 |
| `INSERT` into `customer_orders` | 6,484 |
| `UPDATE customer_orders` | 6,480 |
| `SELECT` from `customers` | 5,357 |
| `SELECT` from `products` | 5,355 |

These are cumulative `pg_stat_statements` counters, not exact per-run cycle totals. Other application/admin operations and earlier executions contribute to the counters.

**Cause found:** the PMM registration script used the ordinary application user `appuser`. A role check showed `appuser` had `rolsuper = false`. The registered QAN collector therefore did not have the intended dedicated PMM monitoring identity/privileges.

**Solution implemented:** create a dedicated PostgreSQL `pmm` account with login and superuser privilege, store its credentials in the separate Kubernetes Secret `platform-postgres-pmm`, and change only the standalone tool `tools/register-postgres-pmm.sh` to read that PMM secret. Do not promote the Django application account and do not modify the original repository registration script.

Percona's PMM 3 PostgreSQL documentation describes a dedicated superuser monitoring account and the use of `pg_stat_statements` or `pg_stat_monitor` for QAN. References:

- https://docs.percona.com/percona-monitoring-and-management/3/install-pmm/install-pmm-client/connect-database/postgresql.html
- https://docs.percona.com/percona-monitoring-and-management/3/use/qan/QAN-stored-metrics.html
- https://docs.percona.com/percona-monitoring-and-management/3/use/commands/pmm-admin/add.html

**Registration result confirmed:** the updated standalone utility removed the existing service, added `platform-postgres`, and showed both:

- `postgres_exporter` — `Running`
- `postgresql_pgstatements_agent` — `Running`

PMM agent — `Connected`.

The PMM service was successfully registered with Service ID `841139ce-9bed-4615-9973-cfbbc09556f1` in the 6 November 2026 output. Service IDs change when a service is removed and added again; do not hard-code the ID.

**Caveat:** the available transcript confirms collector status and PostgreSQL-side statement statistics. It does not include a final screenshot/transcript proving Django statements are now visible in the QAN user interface after the dedicated-account registration. Treat the UI confirmation as pending until checked.

## 10. Problem: setup script refused to run because the registration utility was already changed

**Observed error:**

`STOP: Expected exactly one application-secret reference in the standalone registration utility. No file change made.`

**Cause:** the setup helper expected the old literal assignment:

`POSTGRES_APP_SECRET="${CLUSTER_NAME}-app"`

but the standalone utility had already been updated to:

`POSTGRES_APP_SECRET="${CLUSTER_NAME}-pmm"`.

The guard incorrectly treated an already-correct state as an error.

**Solution:** make the edit repeat-safe:

- If the assignment uses `${CLUSTER_NAME}-pmm`, report already configured and continue.
- If it uses `${CLUSTER_NAME}-app`, back up the utility and change only that assignment to `${CLUSTER_NAME}-pmm`.
- If there is zero or more than one active assignment, stop without writing changes.

The resulting `tools/setup-postgres-pmm-monitoring.sh` completed successfully. It reused the existing password, updated/reused `platform-postgres-pmm`, removed the old PMM service, re-registered PostgreSQL and verified both monitoring agents were Running.

## 11. Problem: PMM registration reads the wrong Kubernetes Secret key for the database name

**Observed mismatch:** the earlier CNPG application Secret used the key `database`, while the original registration script attempted to read `.data.dbname`. In the observed application Secret, `.data.database` decoded to `appdb`; relying on `.data.dbname` was incorrect for that Secret schema.

**Solution:** inspect the actual keys in the Secret before writing a jsonpath expression. The dedicated `platform-postgres-pmm` Secret created for the PMM account includes both `dbname` and `database` keys, each set to `postgres`, to support the existing standalone registration utility without modifying the original registration source.

The PMM registration command explicitly supplies `--database`. PMM 3 defaults this flag to `postgres` when omitted. Percona's PMM 3 guidance recommends creating the PostgreSQL monitoring extension in the `postgres` database to access statistics across databases; confirm the extension placement and the actual QAN view before changing the registered database name.

Reference: https://docs.percona.com/percona-monitoring-and-management/3/install-pmm/install-pmm-client/connect-database/postgresql.html

**Prevention:** document the Secret schema next to every registration utility. Do not assume that two CNPG-generated or manually created Secrets have identical key names. Verify the selected DB name without printing passwords.

## 11. Problem: unregister command says service not found

During one run, unregister printed `Service with name "platform-postgres" not found` and returned a non-zero status. The subsequent inventory check showed no PostgreSQL service, so the service was already absent. The registration step then added it successfully.

A later clean run printed `Service removed.` and showed an empty inventory before re-registering.

**Interpretation:** judge the actual PMM inventory, not this single message in isolation. If inventory is empty, registration is absent; then proceed with the intended add step. If the service still appears, stop and investigate instead of creating a duplicate.

## 13. Problem: a later order count did not match the workload result

The successful 1,000-cycle committed run printed:

```text
PASS: 1000 workload cycles completed in COMMIT mode.
Customers: 3
Products: 4
Orders: 1004
```

A later pasted line showed `Orders: 104`. These observations conflict. The 1,004 value is consistent with four original seed orders plus 1,000 committed workload orders. The `104` value must not be explained away without checking the database; it could reflect a different run/query/UI view, but that is not proven.

**Resolution required:** query the actual Django database:

```sql
SELECT
  COUNT(*) AS total_orders,
  COUNT(*) FILTER (WHERE order_number LIKE 'RS-WORKLOAD-%') AS workload_orders,
  COUNT(*) FILTER (WHERE order_number NOT LIKE 'RS-WORKLOAD-%') AS non_workload_orders
FROM customer_orders;
```

Run this against database `django` and compare the result with the Django Admin display and workload transcript. Ask AI must keep the discrepancy marked unresolved until a fresh count is provided.

## 14. Django/PMM health checklist

- [ ] PostgreSQL CNPG cluster is healthy and has one primary.
- [ ] `platform-postgres-rw` exists and routes to the primary.
- [ ] Local forward 5433 belongs to RunShore's keeper.
- [ ] Django `.env` exists and has mode 600; secrets are not displayed.
- [ ] Django app responds at `http://127.0.0.1:8001/admin/login/`.
- [ ] Seed customer email is `alice.williams@example.test` and product SKU is `RS-KEY-001`.
- [ ] Committed workload cleanup is restricted to `RS-WORKLOAD-*` rows.
- [ ] Advisory lock rejects concurrent workload runs.
- [ ] Database counts reconcile with the workload transcript.
- [ ] PMM `platform-postgres` service is present.
- [ ] `postgres_exporter` and `postgresql_pgstatements_agent` show Running.
- [ ] Fresh workload statements appear in QAN UI (pending explicit verification).
- [ ] PMM remains registered when workload status becomes IDLE.

## 15. Evidence and provenance

Based on the Django setup script and run output dated 6 November 2026, the Django seed/workload implementation and terminal output dated 4–6 November 2026, PMM role and registration output dated 6 November 2026, and Percona PMM 3 documentation links above.
