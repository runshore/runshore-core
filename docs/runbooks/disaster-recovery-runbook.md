# Disaster Recovery Runbook

## PostgreSQL point-in-time recovery (PITR) — implementation and DEMO procedure

**Status:** The repository contains an implemented CloudNativePG recovery-clone workflow and a Kubernetes-scope PITR demonstration. This section documents that implementation. It is **not an approved production incident runbook** and does not authorise recovery or cutover of a customer/LIVE database.

**Source of truth:** the scripts listed below. Re-check them before operational use because provider manifests, operator versions, storage configuration and script behaviour can change.

### 1. Scope and recovery architecture

RunShore's PostgreSQL PITR implementation creates a **separate recovery cluster** named `platform-postgres-pitr` in namespace `postgres`, using the CloudNativePG `Cluster` recovery bootstrap and an explicit UTC `recoveryTarget.targetTime`. The existing source cluster is named `platform-postgres`.

The provider dispatcher in `db-platform/postgres/pitr/kubernetes/create_pitr_clone_cluster.sh` routes:

| Resolved scope/provider | Implementation | Backup source |
|---|---|---|
| `kubernetes`, `local`, `kind`, `vm` (and other local aliases) | `create_pitr_clone_cluster_kubernetes.sh` | Local MinIO Barman Object Store |
| `gcp` | `create_pitr_clone_cluster_gcp.sh` | GCS Barman Object Store |
| `aws`, `azure` | `create_pitr_clone_cluster_cloud.sh` | The source cluster's configured Barman Object Store |

The AWS/Azure implementation reads the backup-store settings and credential Secret references from the running source cluster specification instead of requiring a second copy of bucket/path configuration. The GCP implementation uses the source archive identity and GCS configuration. The clone is created as a new cluster and does not configure a backup section that writes into the source store.

**Qualification:** the dispatcher and provider-specific scripts demonstrate implementation paths. The Kubernetes `run_pitr_demo.sh` is the end-to-end demonstration described below; its successful execution does not, by itself, prove end-to-end acceptance for every cloud provider.

### 2. Kubernetes DEMO procedure — what the script does

Entry point: `db-platform/postgres/pitr/kubernetes/run_pitr_demo.sh`.

This is an automated test against the DEMO PostgreSQL environment. It is not a customer/LIVE recovery procedure.

1. Runs `scripts/runtime/stop_inflight.sh --db postgres --caller $$` for the clean-start policy. Review the environment and in-flight work before using this demonstration; the clean-start helper may stop other PostgreSQL test activity.
2. Uses namespace `postgres`, source cluster `platform-postgres`, database `appdb`, and the shared customer-order-assessment SQL fixtures.
3. Applies `schema.sql` and `seed.sql`. **Important:** `schema.sql` begins with `DROP TABLE IF EXISTS customer_orders` and recreates that table. The script therefore deliberately changes the source DEMO database while preparing the test. Do not run it against a customer/LIVE database or any database where `customer_orders` must be preserved.
4. Creates a CloudNativePG `Backup` resource for `platform-postgres` and waits for phase `completed`. The default timeout is 900 seconds (`PITR_BACKUP_TIMEOUT` can override it); progress is reported while waiting.
5. Inserts marker order `9999`, captures its `created_at` in UTC, and adds a one-second boundary buffer to form the demo recovery target. The script documents why the buffer is used: the row timestamp can precede the actual WAL commit record slightly.
6. Switches WAL and waits for the target WAL segment to appear in `pg_stat_archiver.last_archived_wal`. The archive wait is up to 180 seconds, polling every three seconds.
7. Inserts post-marker order `10000` and waits for its WAL segment to archive as well.
8. Calls `create_pitr_clone_cluster.sh` with the recovery timestamp. The provider-specific script checks for completed backup material, creates the separate clone, and waits for CloudNativePG Ready (up to 1800 seconds).
9. Runs `validation.sql` against the clone. Expected results are orders `5001`, `5002`, `5003` and marker `9999` present, and post-marker order `10000` absent.
10. Writes a timestamped assessment evidence file under `db-platform/postgres/runtime/evidence/<scope>/` and removes the PITR clone by default. Set `KEEP_PITR_CLONE=1` only when the clone must be retained for inspection; later remove it with the cleanup script described below.

The main demonstration's recovery check is the `customer_orders` scorecard in `db-platform/common/assessments/customer-order-assessment/postgres/validation.sql`. It is the validation path used by `run_pitr_demo.sh`.

### 3. Logs and evidence

The demonstration writes its console output to a timestamped log under `shared/logs/postgres/pitr/` and writes an assessment result named `assessment_<timestamp>_result.txt` under `db-platform/postgres/runtime/evidence/<scope>/`.

The evidence records the platform, scope, assessment name, result, source cluster, namespace, backup resource name, recovery target and validation rows. Review the actual scorecard and evidence file; do not infer a PASS from a completion banner alone.

### 4. Clone cleanup

The normal demonstration deletes `platform-postgres-pitr` after saving the scorecard and evidence. If `KEEP_PITR_CLONE=1` was used, remove the clone with:

```bash
bash db-platform/postgres/pitr/destroy/destroy_pitr_clone.sh
```

That script deletes only the named PITR clone in namespace `postgres`. Confirm the cluster name and namespace before running it. The main demonstration also attempts automatic cleanup; a cleanup problem is reported as a warning and may leave the clone for later cleanup.

### 5. Separate legacy validator — do not treat as the demo scorecard

`db-platform/postgres/pitr/validation/validate_pitr_clone.sh` is not invoked by `run_pitr_demo.sh`, and repository search found no other caller. It queries a separate `pitr_validation` table, whereas the main demo validates `customer_orders` through `validation.sql`. Do not substitute this standalone script for the main demo's scorecard without first reconciling its fixtures and intended lifecycle.

The standalone script also retrieves the `platform-postgres-app` Secret and passes the decoded password through a `PGPASSWORD` environment assignment to `kubectl exec`. Review and harden this handling before adopting that script in any operational procedure. Do not print or copy Secret values into logs, tickets or chat.

### 6. Production/LIVE recovery: not yet defined by this implementation note

The clone workflow is useful for recovery testing and isolated recovery inspection. The repository evidence reviewed for this section does not establish an approved end-to-end production incident procedure. Before describing it as production-ready, RunShore still needs documented and tested controls for at least:

- Incident authority, roles, customer communication and approval to recover.
- Backup catalogue/retention verification, backup integrity, WAL continuity and the supported recovery window.
- How the recovery timestamp is selected, expressed in UTC, reviewed and approved against the required RPO.
- Capacity, storage, networking, secrets and dependency readiness for the recovery target.
- Application/database consistency checks beyond the DEMO order-marker assertion.
- A controlled production cutover, connection/DNS redirection, write fencing and prevention of split-brain or concurrent writes.
- Rollback/abort criteria and the recovery of service if validation or cutover fails.
- Measured RTO/RPO, monitoring, audit evidence and post-recovery reconciliation.
- Provider-specific end-to-end acceptance evidence for AWS, Azure and GCP, not just dispatcher/source implementation.

Until these are agreed, validated and approved, use this implementation as a **DEMO/test recovery-clone workflow**, not as instructions to restore or cut over a customer/LIVE database. Do not improvise production cutover commands from the demo scripts.

### 7. Source files reviewed

- `db-platform/postgres/pitr/kubernetes/run_pitr_demo.sh`
- `db-platform/postgres/pitr/kubernetes/create_pitr_clone_cluster.sh`
- `db-platform/postgres/pitr/kubernetes/create_pitr_clone_cluster_kubernetes.sh`
- `db-platform/postgres/pitr/kubernetes/create_pitr_clone_cluster_gcp.sh`
- `db-platform/postgres/pitr/kubernetes/create_pitr_clone_cluster_cloud.sh`
- `db-platform/postgres/pitr/validation/validate_pitr_clone.sh`
- `db-platform/postgres/pitr/destroy/destroy_pitr_clone.sh`
- `db-platform/common/assessments/customer-order-assessment/postgres/schema.sql`
- `db-platform/common/assessments/customer-order-assessment/postgres/seed.sql`
- `db-platform/common/assessments/customer-order-assessment/postgres/pitr_marker.sql`
- `db-platform/common/assessments/customer-order-assessment/postgres/post_pitr.sql`
- `db-platform/common/assessments/customer-order-assessment/postgres/validation.sql`
