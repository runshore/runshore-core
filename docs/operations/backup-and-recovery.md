# Backup and recovery

How RunShore backs up each database and how it proves recovery works. Status: the PostgreSQL recovery assessment is COMPLETE on the clean host (4 minutes 9 seconds, status success, backup taken, a point-in-time clone built and then removed). MySQL and MongoDB recovery assessments exist as scripts and are NOT RUN on the clean host. A backup configuration is not proof that recovery works; only a restore test is.

Recovery here means recovery assessments on RunShore-owned demonstration databases. It is not an approved production incident procedure. Production recovery on a customer system has to be agreed and run by the customer's own process.

## How backups work

| Database | Backup tool | Where backups go | Recovery method |
|---|---|---|---|
| PostgreSQL (CloudNativePG) | Barman Cloud (object store backup and write-ahead log archiving) | MinIO locally, S3 on AWS, Azure Blob on Azure, Google Cloud Storage on GCP | Point-in-time recovery into a separate clone cluster |
| MySQL (Percona XtraDB Cluster) | Operator full backups plus the operator's binary log collector for point-in-time recovery | MinIO locally, S3, Azure or GCS in the clouds | Operator restore resource, in place |
| MongoDB (Percona Server for MongoDB) | Percona Backup for MongoDB (PBM) with oplog archiving | MinIO locally, S3, Azure or GCS in the clouds | Point-in-time restore by date, in place |

Backup storage and its credentials are created during deploy (see the per-database deployment guides). PostgreSQL also installs the Barman Cloud plugin, which replaces the deprecated built-in backup setting in future CloudNativePG versions. The operator is pinned to the version RunShore tested, so the older setting still works today; moving to the plugin is NOT STARTED.

## The recovery assessment, step by step

All three assessments follow the same idea: write known data, take a real backup, write a recovery marker, write more data after the marker, recover to just after the marker, then check that the marker data is present and the later data is absent.

### PostgreSQL

Script: `db-platform/postgres/pitr/kubernetes/run_pitr_demo.sh`. Baseline orders 5001 to 5003 are seeded, a real backup is taken, a marker order 9999 is inserted, the commit time is recorded, then a later "failure" order 10000 is inserted. A clone cluster named `platform-postgres-pitr` is built from the backup and the archived write-ahead logs, with a UTC target time just after order 9999. The clone must contain 5001 to 5003 and 9999 but not 10000. The source cluster is never touched, because recovery goes into a separate cluster. The script picks the clone builder for the scope: a local MinIO version, a Google Cloud Storage version, or a cloud version that reads the backup settings from the running source cluster. The final scorecard is the result.

### MySQL

Script: `db-platform/mysql/pitr/kubernetes/run_pitr_demo.sh`. It follows the same contract as PostgreSQL (baseline orders 5001 to 5003, a real full backup, marker order 9999, a recovery target taken from the database server's clock strictly after the marker, later order 10000, then a scorecard showing 5001 to 5003 and 9999 present and 10000 absent). It uses the operator's backup and restore resources, and the restore goes in place into the cluster. The operator may recreate HAProxy, PITR and database pods during the run, so run it only on the dedicated demonstration cluster.

### MongoDB

Script: `db-platform/mongodb/pitr/kubernetes/run_pitr_demo.sh`. Needs continuous oplog archiving enabled. It seeds data, takes a backup, inserts marker order 9999, adds later orders 10000 and 10001, waits until PBM has archived past the target, restores in place by date and checks the data. This is destructive to the running cluster by design.

## Cleaning up after an assessment

- The PostgreSQL clone should be removed at the end. If it is left running, see `docs/troubleshooting/known-failures.md` (entry about `platform-postgres-pitr`).
- Old assessment backups accumulate in MinIO or the cloud bucket until they are cleared; the troubleshooting guide explains how.

## Evidence

Each run writes logs and evidence under the database's `runtime` folder and appears in the activity feed and the TIMINGS scoreboard. Ask AI can read the evidence with its `list_evidence` and `read_evidence` tools.

## Related

`docs/runbooks/disaster-recovery-runbook.md`, `docs/deployment-guides/postgresql-deployment.md`, `docs/operations/replication-and-failover.md`.
