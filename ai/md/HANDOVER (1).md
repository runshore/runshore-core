# Handover: Complete Kubernetes-Scope Database Assessments (Postgres / MySQL / MongoDB)

## Context

`platform-orchestration-next` is a React/Go platform-orchestration UI (manage-stack.sh: Proxy:9999, Vite:5173, Go:8080), running against a real local k3d cluster with real AWS S3 for backups. Ground rules used throughout: never guess, read actual files before editing, one change at a time, verify with real `kubectl`/`aws` output before proceeding, never trust a claim without independent confirmation.

This session built real, working Kubernetes-scope "Assessment" (backup verification) features for all three databases, end-to-end through the UI. Status below is accurate as of hand-off — verify current state before continuing, since cluster state may have drifted.

## Current Real Status

### Postgres — ✅ Assessment working, PITR demo built but unverified
- Real S3 bucket + IAM auto-provisioned by `deploy.sh` from zero state (idempotent, tested twice).
- `db-platform/postgres/assessment/kubernetes/run_assessment.sh` — triggers a real CNPG `Backup`, polls for completion, reports evidence. **Proven working through the actual UI.**
- `db-platform/postgres/pitr/kubernetes/create_pitr_clone_cluster.sh` — real, proven CNPG-native PITR clone (separate `Cluster` resource, non-destructive to the live cluster). Confirmed working end-to-end earlier this session with a manual test.
- **Just built, NOT yet run/verified:** `db-platform/postgres/pitr/kubernetes/run_pitr_demo.sh` — wires together the existing `db-platform/common/assessments/customer-order-assessment/postgres/*.sql` fixtures (real `customer_orders` table, baseline orders 5001-5003, marker order 9999, post-marker "failure" order 10000) with the proven clone script, to produce a concrete, realistic PITR proof: seed → backup → insert 9999 → capture real commit timestamp → force WAL archive → insert 10000 → real PITR clone to just after 9999 → validate clone has 5001-5003+9999 but NOT 10000, via the existing `validation.sql`.
  - **Next step: run it, read the output, fix whatever breaks.** It has never been executed.
  - Known risk: the `RECOVERY_TARGET` timestamp format produced (`YYYY-MM-DD HH24:MI:SS.US+00`) has NOT been empirically confirmed to work with `create_pitr_clone_cluster.sh`'s `targetTime` field, only reasoned to be compatible (standard Postgres timestamp format). Verify for real.
  - Also un-verified: whether `${ASSESSMENT_DIR}/schema.sql`'s `DROP TABLE IF EXISTS customer_orders` conflicts with anything, and whether running this repeatedly is idempotent.
- Known operational gotcha (root-caused this session, cost significant time twice): **CNPG's WAL archiver can wedge** (named-pipe writer dies, subsequent `wal-archive` calls block forever). Symptom: `last_archived_wal` in `pg_stat_archiver` stops advancing indefinitely. Fix: `kubectl delete pod <primary> -n postgres --wait=true` (forces clean failover, archiver comes back healthy). Always verify via `pg_stat_archiver` before trusting a backup/PITR attempt is genuinely progressing.
- Second gotcha: **`recovery_target_time` needs a real committed transaction at/after the target**, not just an archived WAL segment — `pg_switch_wal()` alone isn't sufficient proof for Postgres to confirm it crossed the target. On an idle cluster this can make PITR hang indefinitely. `run_pitr_demo.sh` handles this correctly (real INSERT transactions, not synthetic switches).

### MySQL (PXC) — ✅ Deploy fully working, ❌ Backup blocked by confirmed upstream Percona bug
- Real deploy pipeline fully wired: `db-platform/mysql/deploy/kubernetes/deploy.sh` now runs secrets → S3 bucket/IAM → S3 secret → render manifest → operator → cluster, all real and idempotent.
- Real bugs found and fixed this session: missing pipeline wiring (`create_secrets.sh`/`render_manifest.sh` were never called), invalid HAProxy CPU limit (`5m` < request), two nonexistent Docker image tags (verified against the real Docker Hub registry API, not guessed), `crVersion`/operator version mismatch, `MYSQL_NAMESPACE` drift (`database` vs actual `mysql`), plaintext `REPLACEME!` password placeholder (now generates real random passwords into a gitignored runtime file).
- `db-platform/mysql/deploy/kubernetes/destroy.sh` was rewritten to be genuinely idempotent — explicitly clears PVC and Percona `keep-job` finalizers, and *verifies* namespace deletion actually completes rather than just requesting it and hoping (this was a real, repeated stuck-namespace problem this session).
- **Backup itself is blocked by a confirmed, well-evidenced upstream Percona defect**, not anything in our code: 5 different `percona-xtradb-cluster-operator:*-backup-*` image tags tested (`1.17.0-pxc8.0`, `1.16.1-pxc8.0`, `1.15.1-pxc8.0`, `1.14.1-pxc8.0`, `1.17.0-pxc8.4`) — the newest (`1.17.0`, both PXC families) has a real `garbd --extended-exit-codes` flag the bundled `garbd` binary doesn't recognize (`FATAL: unrecognised option`); every older tag tested is simply missing the `aws` CLI binary entirely (`aws: command not found`). This is a genuine Percona packaging gap, confirmed via real logs each time, not a config issue on our end.
- **Next step if continuing:** either (a) try `pxc8.4` family tags we haven't tested yet, (b) investigate a custom image layering `awscli` onto an otherwise-working older tag, or (c) accept as documented limitation and move on — this was where we left it. `db-platform/mysql/assessment/kubernetes/run_assessment.sh` is correctly built and will work the moment a working image tag is found; the script itself is not the problem.

### MongoDB (PSMDB) — ✅ Fully working, first try, no issues
- Real S3 bucket + IAM provisioning added to `db-platform/mongodb/deploy/kubernetes/deploy_cluster.sh` via `helm --set` flags (not a separate template-render step, since this deploy already used Helm cleanly).
- `db-platform/mongodb/assessment/kubernetes/run_assessment.sh` — triggers a real `PerconaServerMongoDBBackup` (type: `logical`), polls for completion, reports evidence. **Worked completely cleanly on the very first attempt** — real backup completed in ~15s, confirmed present in S3 independently.
- **Real incident this session, worth knowing about:** during a redeploy, the entire MongoDB cluster and all its PVCs were destroyed (data unrecoverable — `local-path` storage class has `Delete` reclaim policy). Root cause was investigated but genuinely could not be confirmed (Kubernetes events had already rotated out by the time this was noticed; `deploy_operator.sh`'s Helm CRD-install step failed with an ownership conflict but that failure mode shouldn't itself delete anything, so the theory doesn't fully hold up). Recovered by patching the pre-existing, unmanaged CRDs with the labels/annotations Helm needs to adopt them (`app.kubernetes.io/managed-by=Helm`, `meta.helm.sh/release-name`, `meta.helm.sh/release-namespace`), then a clean redeploy worked immediately. **If this recurs, treat it as a real, unsolved risk** — nothing was fixed to definitively prevent recurrence, since the cause was never confirmed.

## Backend/Frontend Wiring (all three databases)

- `ui/backend/routes/platform_kubernetes.go` — `POST /api/v1/platforms/kubernetes/assessment/:platform`, maps platform → real script path (`supportedKubernetesAssessmentPlatforms`). All three (`postgres`, `mysql`, `mongodb`) are registered; MySQL's route works correctly, it's the underlying Percona image that's broken, not the wiring.
- `ui/frontend/src/proxy.js` **and** `ui/frontend/src/server/proxy.js` — both must be kept in sync manually; there is no single source of truth between them (this bit us once this session — `server/proxy.js` was stale for a while after `src/proxy.js` was updated, causing confusing "old behavior after the fix" symptoms). Always diff both after editing one.

## Real Cost Note

All three S3 buckets (`postgres-db-backups-*`, `mysql-db-backups-*`, `mongodb-db-backups-*`) currently exist with real IAM users/policies but were emptied of backup data at the user's request near the end of this session (cost concern, though actual cost was negligible — a few MB to tens of MB total). The buckets and IAM infrastructure themselves were left intact.

## Recommended Immediate Next Steps

1. Run `db-platform/postgres/pitr/kubernetes/run_pitr_demo.sh` for real, fix whatever surfaces.
2. Decide MySQL's path forward (more image tags / custom image / accept limitation).
3. Consider building the equivalent `run_pitr_demo.sh` for MongoDB and MySQL (once unblocked) using the same `customer-order-assessment` fixtures already present under `db-platform/common/assessments/customer-order-assessment/{mongodb,mysql}/`.
4. Commit any uncommitted work — check `git status` first; this session's habit was committing after each real, verified milestone rather than batching.
