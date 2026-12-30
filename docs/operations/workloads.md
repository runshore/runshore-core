# Workloads

A workload is generated load against a RunShore-owned database, so that assessments, monitoring and recovery tests have something real to measure. Workloads are for the demonstration (Platform Operations) databases only. RunShore never generates workload on a live customer database; for those, it only observes the customer's own traffic.

## What runs

| Database | Load tool |
|---|---|
| PostgreSQL | pgbench |
| MySQL | sysbench, run as a pod from a RunShore workload image |
| MongoDB | YCSB (Yahoo Cloud Serving Benchmark), run as a pod; Java is needed where the client runs |

Scripts per database: `db-platform/<database>/workload/` (`start.sh`, `stop.sh`, `status.sh`, and `kubernetes/` for the pod-based implementation). The UI WORKLOADS window calls them.

The MySQL and MongoDB workload images are built with Podman (`db-platform/<database>/workload/kubernetes/build.sh`) and released through `scripts/release/`. Podman is not installed by default; the build needs it.

## Time limit

A workload stops by itself after `WORKLOAD_MAX_MINUTES` (set under ADMIN; default 60; 0 means no limit). This keeps a forgotten workload from filling disk space. `stop.sh` cancels the deadline.

## What is recorded

A sampler reads each workload every 10 seconds and saves it as evidence: throughput, latency and errors, plus tool-specific figures. `latency_ms` means different things per tool: sysbench reports the 95th percentile, pgbench and YCSB report the average. Say which when comparing. See `docs/reference/knowledge/workload-evidence.md`, `workload-report-data.md` and `workloads-window.md`.

## Tests under load

Some tests keep the workload running and the workload reconnects afterwards; others stop it first. See `docs/reference/knowledge/tests-under-load.md`.

## Common problems

- MySQL workload says RUNNING but cannot connect, or a vendor archive is missing: see `docs/troubleshooting/known-failures.md`.
- MongoDB workload says Java is required: install a Java runtime on the host.
- A workload fills a small local cluster: the local scope is tested with one database and one monitoring tool at a time. A local-capacity guard warns when too many databases or tools are deployed (settings in `shared/config/local_capacity.json`); you can override it.
