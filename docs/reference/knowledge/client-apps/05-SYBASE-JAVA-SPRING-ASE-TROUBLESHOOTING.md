# Spring Boot Customer Orders on SAP ASE (Sybase) — Troubleshooting

**Tags:** `sybase` `ase` `sap-ase` `spring-boot` `java` `jconnect` `customer-orders` `runshore_app` `runshore_workload` `relay` `deploy.sh` `teardown.sh`

**Evidence window:** 7–9 November 2026 (local Minikube scope)

## 1. What it is

- App: Spring Boot 4.1.2 on Java 25, "Customer Orders", on `http://127.0.0.1:8082/`. Folder: `tools/client-apps/sybase-java/`.
- Database: `runshore_app` on the shared RunShore ASE server (Deployment `platform-sybase`, namespace `sybase`). The app never uses `assessmentdb`.
- Path: app → `127.0.0.1:15000` (kubectl port-forward under `platform/lib/keep_forwarding.sh`) → Deployment `runshore-app-ase-relay` (alpine/socat) → `svc/platform-sybase:5000`.
- Logins (passwords only in Kubernetes Secrets, never in scripts, logs or source):
  - `runshore_app` — SELECT only on `customers`, `products`, `customer_orders`. Secret `runshore-app-credentials`.
  - `runshore_workload` — SELECT on the 3 tables, INSERT and UPDATE on `customer_orders` only. Secret `runshore-workload-credentials`.
- Day-to-day: `bash tools/client-apps/runshore_apps.sh start|stop|status sybasejava`.
- From clean: `bash tools/client-apps/sybase-java/deploy.sh` (9 phases, no prompts). Undo: `bash tools/client-apps/sybase-java/teardown.sh` (no prompts).
- Reports: deploy/teardown save `tools/client-apps/sybase-java/runtime/logs/<name>_<time>.log`; `runshore_apps.sh` saves `tools/client-apps/runtime/reports/`. App SQL logs: `tools/client-apps/sybase-java/runtime/sql-execution/`.

## 2. Deploy phases (what "PASS" means)

1. Preflight (tools, cluster, ASE ready, `runshore_app` database online).
2. Relay applied and rolled out.
3. Build (`mvn -o -DskipTests package`; previous JAR restored on failure).
4. App login + Secret (create or reuse) and database user.
5. Start: the page opens and shows the empty view ("waiting for the Customer Orders tables").
6. Schema (14 checks) and SELECT grants for `runshore_app` (11 checks, login test).
7. Seed (10 checks): 3 customers, 3 products, 3 orders. Rerun adds nothing.
8. Workload login (14 checks, login test).
9. Smoke test: 6 cycles, every 3rd rolled back → 4 commits, 2 verified rollbacks, orders 3 → 7, seed intact, no password in logs.

## 3. Known issues and fixes

### `kubectl port-forward svc/platform-sybase 5000:5000` connects but the app cannot log in
**CONFIRMED — DIAGNOSED.** ASE listens only on the pod IP (its interfaces file names the pod hostname). A port-forward connects to 127.0.0.1 inside the pod, where nothing listens.
**Fix in use:** the relay Deployment `runshore-app-ase-relay` forwards to the Service; the app's port-forward goes to the relay. The CONNECTION INFO hint for Sybase in the UI still suggests the direct port-forward (platform finding, not fixed).

### Login password stored but login fails / password looks shortened
**CONFIRMED — RESOLVED.** ASE 16.1 passwords are at most 30 characters; a longer one is cut. Generated passwords are exactly 30 characters, and the provisioning repairs a login whose Secret holds a longer value.

### "Msg 10330" or "Msg 10331" when testing the logins
**DESIGN RULE.** These are ASE 16.1 permission refusals (10330: no permission for the statement on the object; 10331: no permission for CREATE TABLE). They are expected for `runshore_app` writes and for anything `runshore_workload` is not granted. The deploy no longer runs these deliberate refusal tests, so they do not appear in its output.

### `verify_workload_login` check 14 failed: "runshore_app is still SELECT only"
**CONFIRMED — RESOLVED.** `runshore_app` had been given INSERT/UPDATE/DELETE by hand. `sql/grant_app_login.sql` now revokes them, but only when `sysprotects` shows such a grant (no warnings otherwise), so `runshore_app` always converges to SELECT only.

### Write test showed AFTER_DELETE=0 after a refused statement
**CONFIRMED — DIAGNOSED.** In ASE 16.1 a refused statement ends the open transaction (TRANCOUNT 0 afterwards). Tests that mix allowed and refused statements must not expect one transaction to survive the refusal.

### Workload: "no identity value after insert"
**CONFIRMED — RESOLVED.** With jConnect, `@@identity` read in a separate statement after a parameterised INSERT came back empty. The workload now sends `INSERT … SELECT @@identity AS order_id` in one batch and checks the update count (1) and the id.

### Order ids have gaps (e.g. 6 and 9 missing)
**DESIGN RULE.** Rolled-back cycles still use identity values. Gaps are expected and are not lost data.

### Page still shows the old layout after a deploy
**CONFIRMED — RESOLVED.** Browser cache. Hard reload (Cmd+Shift+R). A fresh `start` opens a new tab; `ALREADY RUNNING` does not.

### Many relay pod events (Scheduled, Created, Killing) in the Kubernetes Monitor
**DESIGN RULE.** Each deploy creates the relay pod and each teardown deletes it, so every cycle leaves events. Only one relay pod runs at a time; Kubernetes expires events after about an hour.

### Splunk: Ops/sec, Latency and Throughput panels empty while the app runs
**DESIGN RULE.** Those panels read `dbplat:workload`, written only by the platform's own Sybase workload. The client-app workload is not shown there. The app is visible in registration data: `sybase:ase:activity` server connection counts (activity events are JSON; search with `spath log` + `rex`).

## 4. Safety rules

- Never modify, drop or reseed `assessmentdb`; never run app SQL through the assessment executor.
- Never restart or remove `platform-sybase` or its collectors for app work.
- `teardown.sh` exports the app data first (`runtime/assessments/sybasejava/teardown-export-<time>.txt`), then drops the app logins, Secrets, tables and relay. It keeps the `runshore_app` database, its devices, the JAR, the sources and the evidence.
- Workloads are bounded: default 1 worker, 1 s pause, stop after 10 minutes or 600 cycles, rollback every 10th cycle.

## 5. Useful read-only tools

- `bash tools/client-apps/sybase-java/runshore_show_sybasejava_grants.sh` — grants of both logins.
- `bash tools/client-apps/sybase-java/runshore_check_sybasejava_splunk.sh` — app path plus Splunk searches (alerts if Sybase is not registered).
- `bash tools/sybase/runshore_diag_sybase_listener.sh`, `runshore_diag_sybase_activity.sh`, `runshore_diag_sybase_after_unregister.sh`.
