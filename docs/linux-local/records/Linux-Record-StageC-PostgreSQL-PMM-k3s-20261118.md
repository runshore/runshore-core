# Record – Stage C: PMM + PostgreSQL on k3s (Linux VM)

*docs/linux-local/records/Linux-Record-StageC-PostgreSQL-PMM-k3s-20261118.md · 2026-11-18 · scope `kubernetes` · context `k3s` · branch `linux-k3s`*

Environment: Lima VM `runshore-linux` (Ubuntu 24.04.5, 4 vCPU, 12 GiB, 80 GiB), k3s v1.37.2+k3s1, containerd 2.3.7-k3s1. No Docker Engine, no minikube. All actions started from the RunShore UI (`localhost:5173`) unless noted.

## Results

| Time (UTC) | Action | Command run by the backend | Duration | Result |
|---|---|---|---|---|
| 08:25:28 | Platform Deploy | `platform/local/k3s/deploy.sh` | 0.9 s | success – k3s active, node Ready, metrics API, StorageClass `standard` |
| 09:07:00 | PMM deploy ¹ | `SCOPE=kubernetes observability/pmm/deploy/kubernetes/deploy_pmm_stack.kubernetes.sh` | 3m13s | success – Helm `pmm` 1.10.0 (PMM 3.10.0), ClusterIP, PVC 10Gi local-path, 9 dashboards, token saved in ADMIN, client connected |
| 09:38:37 | PostgreSQL deploy | `SCOPE=kubernetes db-platform/postgres/deploy/kubernetes/deploy.sh` | 2m48s | success – CNPG operator, MinIO (images pulled into k3s with crictl), bucket `postgres-backups`, cluster `platform-postgres` 3/3, role `monitor`, validation 10/10 |
| 09:43:46 | PMM registration | `observability/pmm/registration/kubernetes/postgres/register_cnpg_service.sh` | 20 s | success – service `platform-postgres`, postgres_exporter + pg_stat_statements Running |
| 09:45:06 | Failover | `db-platform/postgres/failover/kubernetes/run_failover.sh` | 44 s | HA TEST PASSED – primary -1 force-deleted, -2 promoted, 3/3 Ready, connectivity before and after |
| 09:46:15 | Replication | `db-platform/postgres/replication/kubernetes/run_replication.sh` | 12 s | PASS – marker on replica in 1 s, rows identical, replica read-only |
| 09:46:46 | Recover | `db-platform/postgres/deploy/kubernetes/recover_cluster.sh` | 4 s | OK – healthy, nothing to recover |
| 09:47:22 | Assessment (PITR) | `db-platform/postgres/pitr/kubernetes/run_pitr_demo.sh` | 1m20s | PASS – backup to MinIO, clone restored to the marker time: 5001-5003 FOUND, 9999 FOUND, 10000 NOT_FOUND; clone removed |
| 09:49:13 | Start workload | `db-platform/postgres/workload/kubernetes/start.sh` | 8 s | RUNNING – pgbench through `platform-postgres-rw`, 60-minute limit |
| 10:03 / 10:06 ² | Insights | `platform/lib/insights.sh postgres kubernetes` | 1.2 s | success – 16m40s, ~709 tps average (peak 916), 6.1 ms, 0 errors; PMM 642.7 ops/s (agrees) |
| 10:02 / 11:27 ² | Diagnostics | proxy, read-only kubectl | ~2 s | success on the server – 4 pods, context k3s; output ~730 KB |

¹ Sent from inside the VM with the same request the UI sends (the browser request was going to a Mac copy of RunShore at the time – see the runbook).
² Run through the proxy by a read-only probe script as well as from the UI.

## Evidence files (inside the VM repo)

- `runtime/executions/20261118_082528_platform_local_k3s_deploy_sh.log`
- `runtime/executions/20261118_090700_SCOPE=kubernetes_observability_pmm_deploy_kubernetes_deploy_.log`
- `runtime/failover/postgres/kubernetes/failover_20261118_094507/result.txt`
- `runtime/replication/postgres/kubernetes/replication_20261118_094616/result.txt`
- `db-platform/postgres/runtime/evidence/kubernetes/assessment_20261118_094841_result.txt`
- `runtime/evidence/workload/kubernetes/postgres/20261118_094913/`
- `runtime/evidence/insights/kubernetes/workload-insights-postgres-20261118_100605.md` (and `.json`)
- `runtime/evidence/reports/kubernetes/postgres/20261118_094913/report.json` (and `.md`)
- `runtime/evidence/diagnostics/kubernetes/diagnostics-postgres-20261118_100249.txt`

## Limitations stated honestly

- The failover, replication and PITR tests ran **without** a workload (Insights: "0 test runs overlapped the workload"). Re-run them with the workload started for resilience-under-load evidence.
- `pmm-client` showed 6 restarts: caused by two unplanned VM stops that morning (see the runbook), Running afterwards.
- CNPG warns that native Barman Cloud backup support is deprecated and will be removed in CloudNativePG 1.32 – a future migration, not a failure.
- Only PostgreSQL and PMM are proven on k3s. MySQL, MongoDB, Sybase, Splunk and New Relic are not yet tested on k3s.

## Fixes made during this stage

| Commit | Change |
|---|---|
| `8a20408` | Clean start idempotent on k3s: mongodb/postgres replication teardown with no namespace → OK; sybase workload stop with no pod → OK; postgres workload stop routes by scope (was always Docker); mysql teardown message fits k3s |
| `433c2fc` | UI: while a job started from a panel runs, the group shows DEPLOYING… / REGISTERING… / STARTING… etc. (the live status could read DEPLOYED/REGISTERED before the job finished) |
