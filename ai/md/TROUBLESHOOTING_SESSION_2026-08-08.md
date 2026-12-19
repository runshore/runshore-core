# Troubleshooting Log — Database Assessment Platform

Covers issues found and resolved across two consecutive working sessions
(2026-08-06 through 2026-08-08), spanning PMM registration, MySQL Kubernetes
PITR, the Go backend's Kubernetes routing layer, and the frontend execution
pipeline. Organized by component, each entry follows: **Symptom → Root
Cause → Fix**.

---

## 1. PMM (Percona Monitoring and Management)

### 1.1 PMM Kubernetes deploy/destroy — `OBSERVABILITY_ROOT: unbound variable`

**Symptom:** `observability/pmm/deploy/kubernetes/deploy.sh` and later
`destroy_pmm.sh` both failed immediately with `OBSERVABILITY_ROOT: unbound
variable` under `set -u`.

**Root cause:** `shared/env/pmm.env` references `${OBSERVABILITY_ROOT}`, but
that variable is only defined in `shared/env/platform.env`. Both scripts
sourced `pmm.env` directly without sourcing `platform.env` first.

**Fix:** Added `source "${ROOT_DIR}/shared/env/platform.env"` before the
`pmm.env` source line in both files. Swept the rest of `observability/pmm/`
for the same pattern — no other files had the gap.

### 1.2 PMM secret / pod mismatch — `Invalid username or password`

**Symptom:** After a PMM destroy attempt that itself failed (due to 1.1)
followed by registration attempts, `pmm-agent` authentication failed with
`Invalid username or password`, even though `pmm-0` had been running for
hours.

**Root cause:** The failed destroy left the long-running `pmm-0` pod in
place while a separate action regenerated `pmm-secret`. The pod's cached
credentials no longer matched the secret's current contents.

**Fix:** No code fix — this was a live-environment state issue. Resolved by
a genuinely clean `destroy` (using the fixed script from 1.1) followed by a
fresh `deploy`, which creates the pod and `pmm-secret` together, in sync.

### 1.3 Postgres/MongoDB Kubernetes PMM registration — missing scripts

**Symptom:** `pmm+postgres` and `pmm+mongodb` (unregister) had no
Kubernetes registration scripts at all; the backend route returned
`[NOT IMPLEMENTED]`.

**Fix:** Built `observability/pmm/registration/postgres/kubernetes/
register_cnpg_service.sh`, `.../postgres/kubernetes/unregister.sh`, and
`.../mongodb/kubernetes/unregister.sh`, reusing the already-proven
`pmm-admin config` auth pattern (namespace/agent-auth/URL-encoding/
idempotent-retry) from MySQL's working scripts. Wired into
`ui/backend/routes/registration.go`'s register/unregister maps.

### 1.4 Postgres PMM registration — wrong credentials source

**Symptom:** Postgres registration authenticated to PMM successfully but
failed on the actual service registration step: `password authentication
failed for user "appuser"`.

**Root cause:** The script read credentials from `postgres-app-secret` (a
manually-created Kubernetes secret from `create_postgresql_secret.sh`), but
the CNPG cluster manifest's `bootstrap.initdb` has no explicit `secret:`
field, so CNPG auto-generates its **own** secret with a real, random
password. `postgres-app-secret`'s values were never actually applied to the
database.

**Fix:** Traced the real source by reading `observability/newrelic/deploy/
kubernetes/deploy_postgres_telemetry.sh` (already proven working) — it
reads from `<cluster-name>-app` (`platform-postgres-app`) using
`username`/`password`/`dbname` keys. Updated `register_cnpg_service.sh` to
use the same source. Confirmed live via `kubectl get secret
platform-postgres-app -o jsonpath='{.data}'` before and after the change.

---

## 2. MySQL PXC Deployment & Cluster Stability

### 2.1 `create_secrets.sh` — deploy not idempotent

**Symptom:** Re-running `deploy.sh` without a prior `destroy` failed:
`error: failed to create secret secrets "pxc-db-secrets" already exists`,
even though the script had just deleted that same secret moments earlier.

**Root cause:** `kubectl delete secret ... --ignore-not-found=true`
immediately followed by `kubectl create secret generic ...` — `kubectl
delete` returns once deletion is *requested*, not necessarily once
complete. A classic delete-then-create race.

**Fix:** Replaced the delete+create pair with the idempotent
`kubectl create secret generic ... --dry-run=client -o yaml | kubectl apply
-f -` pattern, matching the same idiom already used two lines above in the
same file for namespace creation.

### 2.2 MySQL `destroy.sh` (Kubernetes) — PVC cleanup fire-and-forget

**Note:** investigated as a hypothesis for the Galera-crash pattern below;
disproven by direct live testing (finalizer check before/after destroy
showed clean removal with `kubernetes.io/pvc-protection` clearing
normally). Not a real bug for MySQL — flagged here only because the
**same** pattern was a real, confirmed bug in **MongoDB's** destroy.sh
(section 4.1).

### 2.3 HAProxy CrashLoopBackOff — probe timeout too aggressive

**Symptom:** `pxc-db-haproxy-0/1` repeatedly crash-looped with `Readiness
probe failed: command timed out ... after 1s` and `Liveness probe failed:
... Lost connection to MySQL server at 'reading initial communication
packet'`, even against an otherwise healthy cluster.

**Root cause:** Confirmed by reading the Percona operator's own source
(`pkg/apis/pxc/v1/pxc_types.go`, v1.20.0): `ReadinessProbes.TimeoutSeconds`
defaults to `1` when unset. On a single local minikube VM running 3 PXC
replicas plus the operator, MinIO, and HAProxy all competing for CPU, a
genuinely healthy node can occasionally take longer than 1 second to
respond.

**Fix:** Added explicit overrides to `db-platform/mysql/manifests/
pxc-cluster.yaml.tpl`:
```yaml
readinessProbes:
  timeoutSeconds: 5
livenessProbes:
  timeoutSeconds: 10
```

### 2.4 Full Galera cluster crash after repeated PITR testing

**Symptom:** `pxc-db-pxc-0/1/2` reported `1/1 Running` at the pod level, but
`mysqld` itself was down inside the container — even a direct socket
connection from inside the pod failed. PXC's own entrypoint logs
self-diagnosed a `FULL_PXC_CLUSTER_CRASH`.

**Root cause:** Genuine Galera quorum loss from an unusually large amount
of destructive testing in one session (multiple full PITR restores,
deliberate logical-failure injection, at least one real upstream `garbd`
crash). Ruled out resource exhaustion directly (`kubectl top nodes` showed
6% CPU / 42% memory at the time).

**Fix:** No code fix possible for an already-corrupted Galera state — full
`destroy.sh` + fresh `deploy.sh` was the only real recovery path. Confirmed
this destroy script (unlike MongoDB's) already performs a genuinely
complete teardown (waits for and force-clears finalizers), so the rebuild
was reliable.

---

## 3. MySQL Kubernetes PITR Assessment (`run_pitr_demo.sh`)

### 3.1 Restore CR missing required `backupSource` field

**Root cause:** `PerconaXtraDBClusterRestore` with `pitr.type=date`
resolves the storage bucket exclusively from
`spec.pitr.backupSource.storageName` — never falls back to the cluster's
own `spec.backup.pitr.storageName`. Confirmed against the operator's real
source (`pkg/pxc/backup/restore.go`).

**Fix:** Added the `backupSource` block to the restore manifest.

### 3.2 Recovery-target timestamp equal to the marker's own commit

**Symptom:** Assessment intermittently failed with order `10000` (which
should be excluded) present in the restored data — or, after a first fix
attempt, with order `9999` (the marker, which should survive) missing
entirely.

**Root cause, in two parts:**
- First failure mode: `RECOVERY_TARGET` was computed as `marker_timestamp +
  1 second`, but the post-marker row could commit inside that same
  1-second buffer window if the script ran fast enough — `created_at` is a
  plain `TIMESTAMP` (second-level precision only, confirmed against
  `schema.sql`), so two fast inserts can share an identical stored value.
- Second failure mode (after naively fixing the first): the recovery
  target was set to the marker row's *own* `created_at`. Percona's
  `pitr.type=date` restore appears to treat the target as an exclusive
  upper bound, so a target equal to the marker's own commit second
  excluded the marker itself.

**Fix:** Restructured the timestamp sequence entirely:
```
insert marker (9999)
  -> capture MARKER_EPOCH
  -> poll the DATABASE SERVER's own clock (never the client's) until it
     advances to a new second strictly AFTER MARKER_EPOCH
  -> capture RECOVERY_TARGET at that later point
  -> poll again until the server clock advances past RECOVERY_TARGET_EPOCH
  -> insert post-marker row (10000)
  -> hard-refuse to proceed unless:
       MARKER_EPOCH < RECOVERY_TARGET_EPOCH < POST_MARKER_EPOCH
```
Confirmed working across multiple full runs, including the scorecard's own
printed boundary proof (e.g. `1786194689 < 1786194691 < 1786194693`).

### 3.3 Post-restore validation before Galera fully resyncs

**Root cause:** The script waited only for the `PerconaXtraDBClusterRestore`
CR's own status (`Succeeded`) — a signal that the restore *job* completed
on one node — not for the other PXC nodes to finish rejoining the Galera
group via SST. Querying and reporting success while the cluster was still
mid-resync risked a false PASS against a fragile cluster.

**Fix:** Added an explicit post-restore wait for `kubectl get pxc` to
report full `state=ready, pxc.status=ready, pxc.ready==pxc.size` before
proceeding to validation.

### 3.4 Scoreboard/scorecard ordering

Same class of issue found and fixed identically across four scripts this
session (Sybase, MongoDB, MySQL Kubernetes, and MySQL Kubernetes again
after a later architecture change moved validation logic around): the
scoreboard/scorecard table was originally printed **before** the final
`ASSESSMENT RESULT`/`... COMPLETE` banners, because table-printing was
fused with the pass/fail computation itself. Fixed by separating
computation (store each order's expected/actual/status in an array) from
display (a dedicated `print_scorecard()` function), called only after the
final banners.

**Status as of this document:** confirmed fixed for Sybase and MongoDB
Docker assessments. For MySQL Kubernetes specifically, this fix was
started but not confirmed re-delivered after the session's focus shifted
to the async execution work (section 6) — verify against the current live
script before considering this closed.

---

## 4. MongoDB Kubernetes

### 4.1 `destroy.sh` — PVC deletion fire-and-forget (real bug, unlike MySQL's)

**Symptom:** A fresh MongoDB deploy crash-looped on startup with WiredTiger
`WT_PANIC` / `libcrypto: bad decrypt` errors — the new deployment's data
directory was encrypted with a new key, but the underlying storage still
held data from the previous deployment, encrypted with the old key.

**Root cause:** `destroy.sh`'s PVC-removal step used `kubectl delete pvc
--all -n mongodb --wait=false` — fired the deletion but never confirmed it
actually completed before the script returned and a new deploy began
reusing the same storage.

**Fix:** Replaced with a call to the script's own existing
`force_delete_resource_type()` helper (already used for `psmdb`/
`psmdb-backup`/`psmdb-restore` earlier in the same file) — generic over any
resource type, and gives PVCs the same wait-then-force-clear-finalizers
treatment those already get.

**Note:** direct live testing (`kubectl get pvc -o jsonpath=...finalizers`
before/after a destroy) showed PVCs cleanly gone with no stuck finalizers
in one specific test run — the fix stands as correctly addressing the
`--wait=false` gap regardless, since a fire-and-forget delete is a latent
race independent of whether any single test happened to observe it.

---

## 5. Docker-Scope Assessment Scripts (Sybase, MySQL, Postgres)

### 5.1 Sybase device initialization never called

**Root cause:** `run_assessment.sh` had its own inline `CREATE DATABASE`
logic and never called the separate `prepare_assessment.sh`, which is
where device initialization actually lived.

**Fix:** Added device init (mkdir + device_init.sql) directly into
`run_assessment.sh` before the `CREATE DATABASE` step. Separately fixed
`shared/env/sybase.env` (blank `DATABASE_ROOT`) and `prepare_assessment.sh`
(wrong path depth, wrong device names, missing `LANG=C`).

### 5.2 Sybase `deploy.sh` — device_init.sql never wired in at all

**Root cause:** The SQL file existed but nothing in `deploy.sh` ever
executed it.

**Fix:** Added the missing step, plus `export LANG=C` (isql throws a locale
allocation error on EL9 without it — confirmed live).

### 5.3 Sybase `deploy.sh` — false `[PASS]` despite real DISK INIT failures

**Symptom:** Every `DISK INIT` call in a deploy run failed with `Msg 5123 ...
DISK INIT encountered an error`, yet the script printed `[PASS] ASE devices
initialized.` immediately after.

**Root cause, two parts:** (a) the directory-creation step
(`mkdir -p /sybase/data /sybase/log /sybase/temp`) was missing from
`deploy.sh` specifically (present in `run_assessment.sh`/
`prepare_assessment.sh`, missed here) — `DISK INIT` needs its target
directory to exist first. (b) the script never checked `isql`'s actual SQL
output for Sybase's own `Msg <n>` error-line prefix — `isql` itself exits 0
even when individual statements fail.

**Fix:** Added the missing `mkdir`/`chmod` step, and now captures and
greps the isql output for `^Msg [0-9]`, failing loudly if found instead of
trusting the shell exit code alone.

### 5.4 MySQL Docker workload — `apt-get`/sysbench on the wrong base image

**Root cause:** The container is Oracle Linux EL9-based (no `apt-get`,
and sysbench isn't in EL9's default repos).

**Fix:** Switched to `mysqlslap` (ships with the MySQL client, no install
needed).

### 5.5 Postgres Docker PMM registration — pgstatements agent stuck Waiting

**Root cause:** `pmm-admin add postgresql` lacked `--database`, so the
agent connected to the default `postgres` database rather than
`assessmentdb`, where `pg_stat_statements` was actually enabled.

**Fix:** Added `--database "${POSTGRES_DATABASE}"`.

---

## 6. Go Backend — Kubernetes Routing & Execution Architecture

### 6.1 `execution.RunScript` argument order reversed — build-breaking

**Symptom:** `go build` failed outright: `cannot use c (variable of type
*gin.Context) as string value`. This meant the Go backend could not start
at all via this code path, which retroactively explains a large share of
earlier "stale backend" symptoms across every scope, not just MySQL.

**Root cause:** `ui/backend/routes/platform_kubernetes.go` called
`execution.RunScript(c, scriptPath)` at three call sites — arguments
backwards relative to the real signature, `func RunScript(script string, c
*gin.Context)`.

**Fix:** Corrected all three call sites to `RunScript(scriptPath, c)`.

### 6.2 MySQL Kubernetes assessment — malformed, non-existent script path

**Root cause:** `supportedKubernetesAssessmentPlatforms["mysql"]` pointed
at `db-platform/mysql/assessment/kubernetes/run_pitr_demo.sh` — a path
that mixes the operator-native backup-only script's directory with the
real PITR script's filename. This path never existed on disk.

**Fix:** Corrected to `db-platform/mysql/pitr/kubernetes/run_pitr_demo.sh`,
the real, now-extensively-validated file.

### 6.3 `repositoryScriptExists` not using `RepositoryRoot()`

**Root cause:** Script-path existence checks resolved via bare
`filepath.Abs()`, relative to the backend process's current working
directory — not `execution.RepositoryRoot()`. Launching the backend from
`ui/backend` (a genuinely common case) would resolve
`db-platform/mysql/deploy/kubernetes/deploy.sh` as
`ui/backend/db-platform/mysql/deploy/kubernetes/deploy.sh`, which does not
exist.

**Fix:** Now resolves via `execution.RepositoryRoot()`, matching what
`execution.RunScript` already does — one consistent repository path
contract for both validation and execution.

### 6.4 Kubernetes MySQL assessment — blocking the HTTP connection for the entire run

**Symptom:** The UI reliably failed with `Unable to reach Go backend
route` for the MySQL Kubernetes assessment specifically, but only ever
*after* a long wait — never immediately. Raising the proxy's fetch timeout
to 20 minutes did not fix it.

**Root cause:** The assessment route used the synchronous
`execution.RunScript`, which holds the HTTP connection open with zero
bytes flowing for the entire run — confirmed via a real end-to-end run to
take ~7 minutes (real backup, PITR binlog processing, a destructive
in-place restore, full Galera resync, then validation). `runner.go`
already had a purpose-built alternative, `RunScriptAsync` +
`GetExecution`, with a comment literally stating long-running assessments
should use it instead — but nothing called it, and no route existed to
poll it.

**Fix:**
- `platform_kubernetes.go`: assessment route now calls
  `execution.RunScriptAsync`, returning `{status, execution_id, log,
  message}` immediately (HTTP 202). New route: `GET /api/v1/platforms/
  kubernetes/assessment/status/:execution_id` → `execution.GetExecution`.
- `proxy.js`: new route `GET /api/kubernetes/assessment/status/
  :execution_id` forwarding to the above.
- `platformApi.js`: new `pollExecutionStatus(executionId)`.
- `usePipeline.js`: `executeDirectTask` now detects `data.execution_id` in
  the response and, if present, polls every 4s via a new
  `pollUntilComplete()` helper — updating the Activity log live with the
  real audit-log content — instead of treating the initial `202` as the
  final result. `pipelineStatus` correctly stays `RUNNING` for the entire
  polling duration, so the existing "another action already running"
  guard (`dbActionBlocked`/`obsActionBlocked` in `useActionGuards.jsx`)
  correctly blocks a second concurrent click.

**Deliberately scoped narrow:** deploy/validate/destroy, Docker-scope
actions, and observability/registration actions remain on the synchronous
`RunScript` — this fix only touches the Kubernetes assessment route.
Broader rollout was discussed and explicitly deferred.

### 6.5 Frontend — stale Vite module cache producing a false "missing export"

**Symptom:** Browser console showed `Uncaught SyntaxError: The requested
module '/src/services/platformApi.js' does not provide an export named
'pollExecutionStatus'`, even though the export was confirmed present on
disk (`grep` showed it at the correct line).

**Root cause:** Stale Vite dev-server module cache after the file changed
underneath a running session — not a real missing export.

**Fix:** No code change. Resolved by a genuinely hard restart of the Vite
dev server (killing the process on its port, not just a browser refresh)
and opening a fresh browser tab rather than reloading the existing one.
**Caveat:** the restart also picked a new port (5174) when 5173 was still
occupied by a stale process — worth checking `lsof -i :5173` before
assuming the dev server restarted cleanly on the expected port.

### 6.6 Duplicate/orphaned files found during this session (not bugs, but worth knowing)

- `ui/frontend/src/proxy.js` — a stale, unreferenced duplicate of
  `ui/frontend/src/server/proxy.js` (confirmed: `manage-stack.sh`'s
  `PROXY_SIGNATURE` and actual start command both reference only
  `src/server/proxy.js`). Deleted.
- `ui/frontend/src/hooks/useRuntime.js` — contains its own, separate,
  unused computation of `dbActionBlocked`. `App.jsx` uses the one from
  `useActionGuards.jsx` instead. Left in place but worth knowing if it
  ever causes confusion during future edits.

---

## 7. General Process Notes

- **File-drift was the single most recurring root cause of wasted effort
  this session.** Repeatedly, a fix believed to be delivered turned out
  not to have landed on the live filesystem, or a stale copy was edited
  instead of the real one. Whenever a fix "doesn't seem to have worked,"
  checking `wc -c` / `shasum` / a targeted `grep` against the actual live
  file — before any further diagnosis — resolved the confusion faster
  than any other single step.
- **`tail -f` on a completed log will sit there forever** — this is
  correct, expected behavior for `tail -f`, not a hang. A separately
  reported "hanging" turned out to be exactly this.
- Several fixes were validated with real, direct evidence rather than
  assumed: reading operator source code directly (Percona PXC and PMM
  admin CLI), decoding and testing actual Kubernetes secret values, and
  running isolated reproductions of specific mechanisms (e.g. the
  Tkinter thread-safety fix for the standalone control GUI) before
  declaring them fixed.
