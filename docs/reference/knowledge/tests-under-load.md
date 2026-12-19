# Tests under load (2 Nov 2026)

## Which tests keep the workload running (design, verified on PostgreSQL)
Every test starts from a clean state using scripts/runtime/stop_inflight.sh.
- Failover and Replication (PostgreSQL, MySQL, MongoDB on Kubernetes) pass
  --keep-workload, so a running workload continues through the test. This is the point:
  to see what an application would see during a failover.
- PITR, assessments and Reset Stack still stop the workload first.
- Tests that start while a workload runs are recorded in runtime/results/under_load.jsonl.
- Sybase is a single instance: no failover or replication tests.

## How each workload survives a failover (design)
- PostgreSQL: pgbench in a reconnect loop through the service platform-postgres-rw
  (which always points at the current primary), with --progress-timestamp.
  Verified 2 Nov: stopped 32 s, reconnected by itself.
- MySQL: sysbench through pxc-db-haproxy with --mysql-ignore-errors=all.
  Not yet tested under a failover.
- MongoDB: YCSB using the replica-set connection string, so the driver finds the new primary.
  Not yet tested under a failover.

## Workload time limit (design)
Workloads stop after a set period, so they cannot fill the disk.

## Recommended sequence
Workload Start -> wait 3 min (warm-up + clean "normal") -> Failover -> wait 2 min -> Insights.
