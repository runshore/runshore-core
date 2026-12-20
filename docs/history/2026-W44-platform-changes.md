# Platform changes, week of 26 October 2026 (v2.4.10 to v2.4.23)

What changed in the Database Assessment Platform, why, and where it lives, plus a query
library for New Relic (NRQL), Splunk (SPL) and PMM (PromQL) that matches the fields this
platform really sends. Each section is self-contained: symptom, cause, what the platform does
now, files, version. Earlier weeks: `docs/history/2026-W43-platform-changes.md`.
Detailed fix steps are also in `docs/troubleshooting.md` (search for the same heading words).
Versions: v2.4.10-v2.4.18 (25 Oct), v2.4.19-v2.4.23 (26 Oct).
Still to come: v2.5.0 (assessment results to Splunk, New Relic and PMM) -- `add_assessment_results.sh`
was written on 25 Oct and had not been run on 26 Oct; it must be re-checked against v2.4.20-v2.4.23
(runner and New Relic dashboard folder changed) before it is run.

## Releases at a glance

| Version | Date | Change |
|---|---|---|
| v2.4.10 | 25 Oct | Week log 19-25 Oct for ASK AI |
| v2.4.11 | 25 Oct | Clean start for every test; MySQL PITR trims old change logs (restore ~6 min instead of ~4 h) |
| v2.4.12 | 25 Oct | MySQL assessment clean-up never waits on a job the operator holds |
| v2.4.13 | 25 Oct | MySQL: release restore/backup jobs whose restore/backup is gone |
| v2.4.14 | 25 Oct | Workload time limit `WORKLOAD_MAX_MINUTES` (ADMIN, default 60) |
| v2.4.15 | 25 Oct | DESTROY of a monitoring tool UNREGISTERs every registered database first |
| v2.4.16 | 25 Oct | PMM token check reads ADMIN after a new token was made |
| v2.4.17 | 25 Oct | PMM DESTROY stops its web link; web-link wrapper stops itself when the target is gone |
| v2.4.18 | 25 Oct | Clean start removes older assessment backups (keeps the newest) |
| v2.4.19 | 26 Oct | New Relic (local Kubernetes): kubelet agent runs privileged, like the clouds |
| v2.4.20 | 26 Oct | Every local-Kubernetes action first checks Docker + Kubernetes answer ([PREFLIGHT]) |
| v2.4.21 | 26 Oct | PostgreSQL registration ignores the PITR clone |
| v2.4.22 | 26 Oct | New Relic DEPLOY installs "Database platform - full overview" |
| v2.4.23 | 26 Oct | PostgreSQL PITR removes its clone when done; destroy_pitr_clone.sh fixed |

## Clean start, idempotency and time limits (v2.4.11-v2.4.14, v2.4.18, v2.4.23)

Rule: every action starts from a cleaned environment, and nothing an action creates is left
running to break the next one. Workloads stop by themselves after a set time so they never fill disk.

### Clean start for every test -- v2.4.11
`scripts/runtime/stop_inflight.sh --db <db> --caller $$` runs at the top of every test entry script
(PITR, failover, replication, assessment; all databases; Docker + Kubernetes). In order: cancel an
unfinished restore (waits), prune old test backups, remove finished PITR/restore pods, tear down
replication-test replicas, stop the workload. It keeps the database and the monitoring tools.
It also deletes a leftover PostgreSQL PITR clone (`platform-postgres-pitr`).

### MySQL PITR took ~4 hours -- v2.4.11
Symptom: restore "running" for hours. Cause: the replay applied every binlog ever archived (501 files).
Now `db-platform/mysql/pitr/kubernetes/trim_pitr_binlogs.sh` deletes binlogs older than the run's own
backup minus 120 s (S3/MinIO/GCS via an `mc` pod, Azure via an `az` pod), and the wait follows the
operator's "N out of M remaining" progress instead of a fixed timeout. Result: ~6 min, PASS.

### Assessment hung at STEP 13 -- v2.4.12, v2.4.13
Symptom: MySQL assessment stuck in clean-up. Cause: `kubectl delete job` waited forever on jobs the
Percona operator holds with a keep-job finalizer, left by a cancelled restore (not, as first thought,
backup jobs). Now deletes use `--wait=false`, `rm_old_pitr_pods.sh` STEP 0 clears the finalizer on jobs
whose restore/backup no longer exists, and `cancel_restore.sh` lifts it first.

### Workloads stop by themselves -- v2.4.14
`platform/lib/workload_timer.sh arm|disarm|check <db>`; ADMIN `WORKLOAD_MAX_MINUTES` (default 60,
0 = no limit). Hooked into all 21 workload start/stop/status scripts. STATUS shows when it will stop,
then FINISHED. Status lines never contain the word "running" (the UI looks for RUNNING anywhere).

### Old assessment backups pile up -- v2.4.18
`platform/lib/prune_test_backups.sh <db>` (called by clean start) keeps the newest `pitr-demo-*`
backup per database and removes older ones. MySQL/MongoDB get the `percona.com/delete-backup`
finalizer first so the files go too; PostgreSQL files go by CloudNativePG retention (10 days).

### PostgreSQL PITR left its clone running -- v2.4.23
Symptom: `platform-postgres-pitr` still running after a PITR (CPU/memory), and PMM DEPLOY then failed
"Expected exactly one CNPG cluster; found 2". Now `db-platform/postgres/pitr/kubernetes/run_pitr_demo.sh`
ends with STEP 9: remove the clone once the scorecard and evidence are saved (every scope; a removal
problem only warns; the next clean start also removes it). Keep it for inspection: `KEEP_PITR_CLONE=1`,
then `db-platform/postgres/pitr/destroy/destroy_pitr_clone.sh`. MySQL PITR already cleans up (STEP 13);
MongoDB PITR restores in place (no second cluster).

### destroy_pitr_clone.sh: "LOG_ROOT: unbound variable" -- v2.4.23
Cause: `shared/env/postgres.env` does not set LOG_ROOT (by design: scripts derive paths from ROOT_DIR),
and the script forgot to. Now it sets `LOG_ROOT="${LOG_ROOT:-${ROOT_DIR}/shared/logs}"`, as run_pitr_demo.sh does.

## Docker / Kubernetes availability (v2.4.20)

### "MySQL namespace not found" when Docker was down -- v2.4.20
Symptom (26 Oct 12:45): SPLUNK UNREGISTER failed "Unable to connect to the server: dial tcp
127.0.0.1:62049 ... timed out" then "[ERROR] MySQL namespace not found: mysql". Cause: Docker Desktop's
VM was down, so every kubectl call failed and the script blamed the namespace.
Now every local-Kubernetes action (paths with `/kubernetes/`: REGISTER, UNREGISTER, DEPLOY, DESTROY,
VALIDATE, failover, PITR, replication, assessment; every tool and database) starts with
`platform/lib/cluster_preflight.sh`: `docker ps -q` (15 s) then `kubectl --context minikube get
--raw=/readyz` (10 s). If either fails: "[ERROR] Docker is not answering ... Nothing was run or changed.
Fix: click KUBERNETES DEPLOY". KUBERNETES DEPLOY restarts a hung Docker and resumes the databases.
Not checked: KUBERNETES DEPLOY, RECOVER (own check), the status poll, Docker scope, clouds (they keep
`platform/lib/cluster_deployed_guard.sh`). Code: `ui/backend/execution/cluster_preflight.go`
(`withClusterPreflight`, used by `RunScript` and `executeAsync`), tests `cluster_preflight_test.go`
and `platform/lib/cluster_preflight_test.sh`.

### Why Docker Desktop hung on 26 Oct (investigation)
Evidence: `~/Library/Containers/com.docker.docker/Data/log/{host,vm}/` (rotated files have no `.log`
suffix -- search them too). Timeline: VM healthy until 12:23:17; its log then simply stops; the Mac side
lost it at 12:23:21-23 ("multiplexer is offline"); "VM has stopped gracefully" 12:24:21; Docker Desktop
still showed "running" until KUBERNETES DEPLOY restarted it at 12:49. Ruled out: Mac sleep (pmset),
out-of-memory (OOMKilled=false, no kernel OOM, Mac 71% free), disk (27% minikube, 60% Mac), and no
platform action ran 12:00-12:45. Most likely the Linux VM kernel froze under load; Docker runs it with
`loglevel=1 panic=0`, so nothing is recorded. Next time run `docker desktop diagnose` BEFORE restarting.
Read-only checker: `~/Downloads/check_docker_crash.sh`.

### minikube CPU (open)
Docker Desktop has 8 CPUs (Mac has 12), but the existing minikube container is still capped at 6
(`docker inspect minikube` NanoCpus=6000000000); `minikube start` cannot change an existing cluster
("You cannot change the CPUs for an existing minikube cluster"). `~/Downloads/resize_minikube_cpu.sh`
(docker update --cpus) is written but not run.

## Monitoring tools (v2.4.15-v2.4.17, v2.4.19, v2.4.21, v2.4.22)

### DESTROY unregisters first -- v2.4.15
DESTROY of New Relic / PMM / Splunk runs UNREGISTER for every database the Registration status shows,
then destroys (chained with &&; a failed UNREGISTER stops it). Code:
`ui/backend/routes/observability_destroy_guard.go` (`observabilityDestroyCommand`).

### PMM token -- v2.4.16 (and earlier)
The PMM token is made automatically (service account `dbplat-platform`, `observability/pmm/lib/ensure_token.sh`)
and saved in ADMIN as PMM_SERVER_TOKEN -- no PMM web page needed, added at most once. v2.4.16: the check
`unset`s the old environment copy so it reads the new one from ADMIN.

### PMM web link -- v2.4.17
`platform/lib/keep_forwarding.sh` stops itself after 3 "NotFound" answers (target gone); PMM DESTROY stops
the link (script path was used before it was set).

### New Relic DEPLOY timeout on minikube -- v2.4.19
Symptom: DEPLOY timed out waiting for the kubelet DaemonSet. Real cause: pods Pending "Insufficient cpu"
(6 of 6 CPUs reserved by requests, real use ~1). Raising Docker Desktop to 8 CPUs fixed it. v2.4.19 also
made the local kubelet agent privileged (`--set newrelic-infrastructure.privileged=true`), same as the
clouds. Correction: the v2.4.19 CHANGELOG line says "crash-loops as non-root"; the evidence showed
"Insufficient cpu", not a crash-loop.

### PMM DEPLOY: "Expected exactly one CNPG cluster; found 2" -- v2.4.21
Cause: the PITR clone `platform-postgres-pitr` counted as a second PostgreSQL cluster. Now
`platform/lib/cnpg_main_cluster.sh` (`cnpg_main_clusters`, `cnpg_pitr_clones`) lists CNPG clusters
without names containing "pitr" (same rule as the Splunk collector `observability/splunk/lib/workload_to_splunk.py`).
Used by PMM register/unregister, Splunk metrics register and New Relic register_cnpg_service; they print
"Not counted (PITR clone): ...". Two real clusters are still refused. New Relic used to take the first
cluster alphabetically (right only by luck). Test: `platform/lib/cnpg_main_cluster_test.sh`.

### New Relic dashboards -- v2.4.22
New Relic DEPLOY step 9 creates/updates (by name) 6 dashboards from `observability/newrelic/dashboards/dbplat-*.json`
via `install_dashboards.sh` / `install_dashboards.py`: "Database platform - overview", "Workload - <database>"
(MySQL, PostgreSQL, MongoDB, Sybase ASE) and "Database platform - full overview" (4 pages, 33 panels:
Overview, PostgreSQL, MySQL, Kubernetes; built by `build_full_overview.py`). Each panel has candidate
queries plus a probe; the first with data is kept; a database not registered keeps its queries and fills
in later. Links go to CONNECTION INFO (`runtime/state/newrelic/dashboards.json`).
Needs ADMIN `NEW_RELIC_USER_API_KEY`: a User key, `NRAK-...`, 32 characters (one.eu.newrelic.com -> your
name -> API keys -> Create a key -> type User). A wrong key gives "authentication required" in step 9.
Latency panels say "not collected by New Relic" (the integrations do not report it).

## New Relic data model (facts to get queries right)

- Account 7830362, EU region (one.eu.newrelic.com). The SQL integrations run in the
  `newrelic-bundle-nrk8s-kubelet` pod; their config is ConfigMap `newrelic-bundle-nrk8s-integrations-cfg`
  (`mysql-config.yml`, `postgres-config.yml`), written by REGISTER.
- MySQL: event `MysqlSample`, entity `pxc-db-haproxy.mysql.svc.cluster.local:3306` (remote monitoring
  through HAProxy). Fields include `net.threadsConnected`, `net.threadsRunning`, `net.maxUsedConnections`,
  `query.queriesPerSecond`, `query.questionsPerSecond`, `query.slowQueriesPerSecond`, `query.com*PerSecond`,
  `db.innodb.bufferPoolPages{Data,Free,Total}`, `db.innodb.rowLock*`, `db.openTables`, `net.bytes*PerSecond`,
  `net.aborted*PerSecond`.
- PostgreSQL: events `PostgresqlDatabaseSample`, `PostgresqlInstanceSample`, `PostgresqlTableSample`,
  `PostgresqlIndexSample`. There is NO `database` attribute: the database is `entityName = 'database:appdb'`
  (a `WHERE database = 'appdb'` returns nothing). Fields: `db.commitsPerSecond`, `db.rollbacksPerSecond`,
  `db.connections`, `db.maxconnections`, `db.bufferHitsPerSecond`, `db.readsPerSecond`,
  `db.rows{Returned,Fetched,Inserted,Updated,Deleted}PerSecond`, `db.deadlocksPerSecond`,
  `db.conflicts.{locks,snapshot,bufferpin,deadlock,tablespace}PerSecond`, `db.tempFilesCreatedPerSecond`,
  `db.tempWrittenInBytesPerSecond`, `db.{read,write}TimeInMillisecondsPerSecond`.
  Check field names any time with `SELECT keyset() FROM PostgresqlDatabaseSample SINCE 30 minutes ago`.
- Kubernetes: `K8sContainerSample` (`cpuUsedCores`, `memoryWorkingSetBytes`, `restartCount`, `podName`,
  `containerName`, `namespaceName`), `K8sPodSample` (`status`), `K8sNodeSample` (`cpuUsedCores`,
  `allocatableCpuCores`, `memoryWorkingSetBytes`, `allocatableMemoryBytes`).
- The Data explorer's list of event types lags: a new type can be queried before it is listed.
  Per-second rates need a few samples: use 30 minutes or more on a fresh start.
- Rejected data shows in `SELECT * FROM NrIntegrationError SINCE 1 hour ago`.
- How it was proven on 26 Oct that MySQL collection worked: running nri-mysql by hand inside the agent
  pod (`/var/db/newrelic-infra/newrelic-integrations/bin/nri-mysql -metrics -pretty` with the env from
  `mysql-config.yml`) printed MysqlSample JSON, exit 0; data then appeared (637 samples in an hour).

## Query library

### New Relic: MySQL in one query (now; add TIMESERIES for a chart)
```sql
SELECT latest(`net.threadsConnected`) AS 'Connections', latest(`net.threadsRunning`) AS 'Running threads', average(`query.queriesPerSecond`) AS 'Queries/s', average(`query.slowQueriesPerSecond`) AS 'Slow queries/s', average(`query.comSelectPerSecond`) AS 'SELECT/s', average(`query.comInsertPerSecond`) AS 'INSERT/s', average(`query.comUpdatePerSecond`) AS 'UPDATE/s', average(`query.comDeletePerSecond`) AS 'DELETE/s', average(`query.comCommitPerSecond`) AS 'COMMIT/s', latest(`db.innodb.rowLockCurrentWaits`) AS 'Row lock waits', latest(`db.openTables`) AS 'Open tables', average(`net.abortedConnectsPerSecond`) AS 'Aborted connects/s' FROM MysqlSample SINCE 30 minutes ago TIMESERIES
```

### New Relic: MySQL workload "now" in one query (sums across nodes and containers)
Sum across facets = average x number of entities/containers; `filter()` picks the event type.
```sql
SELECT filter(average(`query.questionsPerSecond`), WHERE eventType() = 'MysqlSample') * filter(uniqueCount(entityName), WHERE eventType() = 'MysqlSample') AS 'Ops/sec',
       (filter(average(`net.abortedClientsPerSecond`), WHERE eventType() = 'MysqlSample') + filter(average(`net.abortedConnectsPerSecond`), WHERE eventType() = 'MysqlSample')) * filter(uniqueCount(entityName), WHERE eventType() = 'MysqlSample') AS 'Errors/sec',
       filter(average(`net.threadsConnected`), WHERE eventType() = 'MysqlSample') * filter(uniqueCount(entityName), WHERE eventType() = 'MysqlSample') AS 'Connections',
       filter(average(cpuUsedCores), WHERE eventType() = 'K8sContainerSample' AND namespaceName = 'mysql') * filter(uniqueCount(podName, containerName), WHERE eventType() = 'K8sContainerSample' AND namespaceName = 'mysql') AS 'CPU (cores)',
       filter(average(memoryWorkingSetBytes), WHERE eventType() = 'K8sContainerSample' AND namespaceName = 'mysql') * filter(uniqueCount(podName, containerName), WHERE eventType() = 'K8sContainerSample' AND namespaceName = 'mysql') / 1073741824 AS 'Memory (GiB)'
FROM MysqlSample, K8sContainerSample SINCE 5 minutes ago
```
(Written 26 Oct, not yet run against the account.) Per-pod charts need their own query, e.g.
`SELECT sum(`_c`) AS `cores` FROM (SELECT average(cpuUsedCores) AS `_c` FROM K8sContainerSample WHERE namespaceName = 'mysql' FACET podName, containerName TIMESERIES 1 minute LIMIT MAX) FACET podName TIMESERIES 1 minute`.

### New Relic: MySQL slow queries
```sql
SELECT average(`query.slowQueriesPerSecond`) AS 'Slow queries/s' FROM MysqlSample SINCE 15 minutes ago TIMESERIES
```
To produce some: `~/Downloads/make_slow_queries.sh` (4 sessions of `SELECT SLEEP(2)` through
pxc-db-haproxy for 3 minutes; `SET SESSION long_query_time=1` only in its own sessions; no global setting
changed; kills its own leftovers first; root password read from the secret, never printed).

### New Relic: PostgreSQL in one query (verified field names)
```sql
SELECT average(`db.commitsPerSecond`) AS 'Commits/s', average(`db.rollbacksPerSecond`) AS 'Rollbacks/s', latest(`db.connections`) AS 'Connections', latest(`db.maxconnections`) AS 'Max connections', average(`db.rowsFetchedPerSecond`) AS 'Rows fetched/s', average(`db.rowsInsertedPerSecond`) AS 'Inserted/s', average(`db.rowsUpdatedPerSecond`) AS 'Updated/s', average(`db.rowsDeletedPerSecond`) AS 'Deleted/s', average(`db.bufferHitsPerSecond`) AS 'Buffer hits/s', average(`db.readsPerSecond`) AS 'Disk reads/s', average(`db.deadlocksPerSecond`) AS 'Deadlocks/s', average(`db.tempWrittenInBytesPerSecond`) AS 'Temp bytes/s' FROM PostgresqlDatabaseSample WHERE entityName = 'database:appdb' SINCE 30 minutes ago TIMESERIES
```
Is data arriving: `SELECT count(*) FROM PostgresqlDatabaseSample SINCE 30 minutes ago FACET entityName`.

### Splunk: what the platform sends
`index=main`. `sourcetype=dbplat:workload` (`database`, `ops_per_sec`, `latency_ms`, `errors`),
`dbplat:dbstats` (per `node`; MySQL `wsrep_cluster_size`, `state`, `threads_connected`, `threads_running`,
`questions_per_sec`, `buffer_pool_hit_pct`, `innodb_rows_*_per_sec`, `wsrep_local_{recv,send}_queue`;
PostgreSQL `numbackends`, `cache_hit_pct`, `xact_commit_per_sec`, `xact_rollback_per_sec`,
`tup_{returned,fetched,inserted,updated,deleted}_per_sec`, `blks_{read,hit}_per_sec`, `deadlocks_per_sec`),
`dbplat:resources` (`pod`, `container`, `cpu_millicores`, `memory_mib`), MySQL error log `mysql:pxc`,
PostgreSQL (CloudNativePG JSON) log `postgresql:postgres`; CNPG exporter metrics `index=postgres_metrics`
if that add-on is deployed. Collector: `observability/splunk/lib/workload_to_splunk.py`.

### Splunk: every database's health in one table
```spl
index=main (sourcetype="dbplat:workload" OR sourcetype="dbplat:dbstats" OR sourcetype="dbplat:resources")
| stats avg(ops_per_sec) as ops_s, perc95(latency_ms) as p95_latency_ms, sum(errors) as errors,
        avg(threads_connected) as connections, avg(buffer_pool_hit_pct) as cache_hit_pct, max(memory_mib) as max_mem_mib by database
| eval ops_s=round(ops_s,0), p95_latency_ms=round(p95_latency_ms,1), status=case(p95_latency_ms>100,"SLOW", true(),"HEALTHY")
| table database status ops_s p95_latency_ms errors connections cache_hit_pct max_mem_mib
```

### Splunk: MySQL Galera cluster health per node
```spl
index=main sourcetype="dbplat:dbstats" database="mysql"
| stats latest(state) as state, latest(wsrep_cluster_size) as cluster_size, max(wsrep_local_recv_queue) as max_recv_q,
        max(wsrep_local_send_queue) as max_send_q, avg(questions_per_sec) as qps, latest(threads_running) as running by node
| eval qps=round(qps,0), healthy=if(state="Synced" AND cluster_size=3,"YES","NO")
```

### Splunk: PostgreSQL health in one row
```spl
index=main database="postgres" (sourcetype="dbplat:workload" OR sourcetype="dbplat:dbstats" OR sourcetype="dbplat:resources")
| stats avg(ops_per_sec) as ops_s, perc95(latency_ms) as p95_latency_ms, avg(xact_commit_per_sec) as commits_s,
        avg(xact_rollback_per_sec) as rollbacks_s, avg(cache_hit_pct) as cache_hit_pct, max(numbackends) as max_connections,
        sum(deadlocks_per_sec) as deadlocks
| eval rollback_pct=round(rollbacks_s/(commits_s+rollbacks_s)*100,2)
```

### Splunk: latency SLO (% of minutes with p95 under 50 ms)
```spl
index=main sourcetype="dbplat:workload"
| bin _time span=1m | stats perc95(latency_ms) as p95 by _time database
| eval within_slo=if(p95<=50,1,0) | stats count as minutes, sum(within_slo) as good by database
| eval slo_pct=round(good/minutes*100,2)
```

### Splunk: MySQL error log by subsystem
```spl
index=main sourcetype="mysql:pxc" (Warning OR ERROR)
| rex field=_raw "\[(?<severity>Warning|ERROR)\] \[(?<code>[^\]]+)\] \[(?<subsystem>[^\]]+)\] (?<message>[^\"\\\\]{0,200})"
| where isnotnull(severity) | stats count, latest(_time) as last_seen by severity subsystem | sort - count
```
(The Splunk queries use field names from the platform's own dashboards and collector; they were not run
against Splunk on 26 Oct.)

### PMM (PromQL, PMM -> Explore, data source Metrics)
PostgreSQL is registered as `service_name="platform-postgres"` (primary, `platform-postgres-rw`), with
`postgres_exporter` and the Query Analytics agent `postgresql_pgstatements_agent`.
```promql
count by (__name__) ({service_name="platform-postgres"})
pg_up{service_name="platform-postgres"}
sum(rate(pg_stat_database_xact_commit{service_name="platform-postgres"}[5m]))
100 * sum(rate(pg_stat_database_blks_hit{service_name="platform-postgres"}[5m])) / (sum(rate(pg_stat_database_blks_hit{service_name="platform-postgres"}[5m])) + sum(rate(pg_stat_database_blks_read{service_name="platform-postgres"}[5m])))
100 * sum(pg_stat_database_numbackends{service_name="platform-postgres"}) / max(pg_settings_max_connections{service_name="platform-postgres"})
sum by (state) (pg_stat_activity_count{service_name="platform-postgres"})
sum(increase(pg_stat_database_deadlocks{service_name="platform-postgres"}[1m]))
sum by (datname) (pg_database_size_bytes{service_name="platform-postgres"})
```
Slow/top queries: PMM -> Query Analytics, Service Name `platform-postgres`, sort by Query Time.
The PMM "Workload - <database>" dashboards filter on `node_name=~"$node"` (from `label_values(pg_up, node_name)`).

## Open items (26 Oct)
- Stage 3 `add_assessment_results.sh` (v2.5.0): re-check against v2.4.20-v2.4.23, then run.
- minikube still capped at 6 CPUs: `~/Downloads/resize_minikube_cpu.sh`, or build resizing into KUBERNETES DEPLOY.
- New Relic Helm release could be left `pending-upgrade` by an interrupted DEPLOY; DEPLOY should recover it
  (e.g. `helm rollback` to the last deployed revision) for every tool.
- MySQL was destroyed at 13:06 on 26 Oct; MySQL panels stay empty until it is deployed and registered again.
