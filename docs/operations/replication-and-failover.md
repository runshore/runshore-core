# Replication and failover

How RunShore tests replication and high availability for each database. Status: scripts exist for all three databases on the Kubernetes scope; they are NOT RUN on the clean host. Replication tests and failover tests are separate on purpose: a replication test never kills a primary, and a failover test does.

Every test starts from the same clean state: unfinished restores, clones, replication replicas, older runs and the database's workload are stopped first (`scripts/runtime/stop_inflight.sh`).

## Replication

| Database | What the test proves | Script |
|---|---|---|
| PostgreSQL | A committed transaction on the primary reaches a replica through asynchronous write-ahead-log streaming | `db-platform/postgres/replication/kubernetes/run_replication.sh` |
| MySQL | A committed transaction on the cluster reaches a separate asynchronous replica server (a Percona Server pod named `mysql-async-replica`) | `db-platform/mysql/replication/kubernetes/run_replication.sh` |
| MongoDB | A committed write on the primary reaches a secondary through the native replica set | `db-platform/mongodb/replication/kubernetes/run_replication.sh` |

Each test has a teardown script (`teardown_replication.sh`) that removes only the disposable test artefact. It never removes a cluster member, stops replication or changes the high-availability configuration. For PostgreSQL and MongoDB, replication is the database's own native mechanism between the existing cluster members. The output ends with a replication scorecard.

## Failover (high availability)

| Database | What happens | Script |
|---|---|---|
| PostgreSQL | The three-instance CloudNativePG cluster loses its primary; the operator promotes a standby | `db-platform/postgres/failover/kubernetes/run_failover.sh` |
| MySQL | One of the three Percona XtraDB Cluster members is deliberately removed; the test checks the surviving quorum and the data, waits for the operator to recover the member, and validates the cluster is back to three members | `db-platform/mysql/failover/kubernetes/run_failover.sh` |
| MongoDB | The current primary is terminated; the replica set elects a different primary that accepts writes; the set returns to three healthy members; assessment data is still there | `db-platform/mongodb/failover/kubernetes/run_failover.sh` |

Failover tests deliberately fail a live database member. They are for RunShore's own demonstration databases only. They are not run against a customer's live system. A failed failover test is explained in the troubleshooting guide (entry "A FAILOVER test fails: what did the cluster do?").

## Recovery from a full MySQL cluster crash

A full Galera (PXC) crash is recovered with the RECOVER action (`db-platform/mysql/deploy/kubernetes/recover_cluster.sh`). It bootstraps from the most advanced node and reports the result. Graceful shutdown avoids needing it, because the operators are paused in order (PXC and PSMDB `spec.pause`, CNPG hibernation).

## Reading the result

Results are written as evidence and appear on the scoreboard. Replication and failover timings are counted by the rules in `docs/reference/knowledge/timings-how-counted.md`.

## Related

`docs/operations/backup-and-recovery.md`, `docs/operations/workloads.md`.
