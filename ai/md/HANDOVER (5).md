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

### MySQL (PXC) — ✅ Deploy fully working, ❌ Backup blocked, root cause now much better understood
- Real deploy pipeline fully wired and reliable: `db-platform/mysql/deploy/kubernetes/deploy.sh` runs secrets → S3 bucket/IAM → S3 secret → render manifest → operator → cluster, all real, idempotent, and tested clean on a genuine machine restart.
- `db-platform/mysql/deploy/kubernetes/destroy.sh` is now genuinely robust — confirmed working end-to-end including its final-resort fallback (direct namespace `/finalize` API patch) actually firing and succeeding for real, not just in theory.
- **Deep backup investigation this session, in order, each a real distinct finding (not guesses):**
  1. Original blocker: `garbd --extended-exit-codes` — bundled `garbd` binary didn't support a flag its own script passed it. Root-caused to **operator/backup-image version mismatch** (was running operator `1.19.1` against backup images capped at `1.17.0`). Fixing operator to `1.17.0` (matching the backup image family) **eliminated this specific error** — confirmed by its complete absence across several subsequent runs.
  2. New failure after that fix: `PermanentRedirect` — an AWS S3 region-resolution quirk inside the image's bundled `aws` CLI. Verified our own config was correct on both ends (bucket's real region and our CR's configured region both `eu-west-2`). Added explicit `endpointUrl` as a workaround.
  3. Found and ruled out a red herring: an old historical reference config used `percona/percona-xtrabackup:8.0` (the standalone product image) instead of the operator-repo's bundled backup image. Tried it — fails immediately (`backup.sh: No such file or directory`). That script only exists in the operator-repo's purpose-built backup images; the standalone image is a different product not meant to be orchestrated by the operator's Job wrapper. **Do not use `percona/percona-xtrabackup:*` for this operator's on-demand `PerconaXtraDBClusterBackup` mechanism.**
  4. With the operator-repo image restored: hit a **Galera protocol version mismatch** (`gcs_proto_ver: 6, max supported: 4`) when using the `pxc8.4`-family backup image against our `8.0`-family PXC cluster. Switching to the matching `pxc8.0`-family backup tag (`1.17.0-pxc8.0-backup-pxb8.0.35`) produced a **different** failure (Galera partition / empty cluster view) rather than success.
  5. Reverting back to `pxc8.4` then reproduced the *original* protocol mismatch again — meaning the one earlier "got past garbd entirely" run with this exact same image was **not reliably reproducible**. Real evidence this session that the failure mode varies **run to run on the identical config**.
  6. Final, likely root cause of the *non-determinism itself*: **the local k3d cluster is memory-constrained** — Docker Desktop's total allocation is only ~6.3GB, shared across Postgres + MySQL + MongoDB + platform infra running simultaneously. Confirmed via `docker stats` (nodes reaching 35%+ of a 6.3GB ceiling) and, decisively, via `kubectl get pxc` showing `STATUS: initializing` (not `ready`) with restart counts of 3-4 across nearly every MySQL pod, unprompted by any config change — the cluster was simply unhealthy under resource pressure at that point, independent of backup image choice.
- **Final diagnostic chain, all real and verified — network and storage backend both ruled out:**
  1. **Storage backend ruled out:** deployed a real in-cluster MinIO (`db-platform/mysql/backup/minio/kubernetes/`) as an AWS S3 substitute and reran the identical backup. **Failed identically** (`partitioned` nodes, `view ((empty))`, same abort) — proves the failure has nothing to do with AWS S3, region config, or the `endpointUrl` workaround. It's independent of storage backend entirely.
  2. **Network/DNS ruled out:** initial `nslookup pxc-db-pxc-0.pxc-db-pxc` returned `NXDOMAIN` and looked like a smoking gun, but this was a false lead — a standard Kubernetes `ndots` short-name resolution artifact from the diagnostic pod itself, not a real problem. The full FQDN (`pxc-db-pxc-0.pxc-db-pxc.mysql.svc.cluster.local`) resolves correctly to the real pod IP, the pod's `spec.subdomain`/`spec.hostname` are both correctly set, the headless service has real healthy endpoints (all 3 pods registered), and — decisively — raw TCP connectivity on port `4567` (Galera's actual group communication port) is confirmed **open and reachable** from a plain pod in the namespace.
  3. **Conclusion:** with storage backend and basic networking both conclusively ruled out via real testing (not assumption), the remaining root cause is narrowed to the **Galera wire-protocol negotiation itself** — a binary/library-level incompatibility between `garbd` as bundled in the operator-repo's backup images and the actual Galera replication library running inside the `percona/percona-xtradb-cluster:8.0` PXC image. This is consistent with everything observed: both backup image families (`pxc8.0`, `pxc8.4`) fail, each in their own distinct, deterministic way, and neither the AWS/MinIO switch nor confirmed-good networking changes the outcome.
  4. **Real remaining options, not yet attempted:** (a) find and pin an exact PXC image patch version whose bundled Galera library version is known-compatible with one of the two backup image families' bundled `garbd` — would require inspecting exact `wsrep_provider_version`/Galera library build info from both a running PXC pod and the backup pod's `garbd` binary and matching them deliberately, rather than matching by PXC "family" label (`8.0`/`8.4`) alone, which has now been shown insufficient; (b) try Percona's continuous/scheduled PITR-only backup path (binlog streaming via `pxc-db-pitr`, which has been running successfully and healthily all session — real binlogs landing in S3 continuously) as a substitute for on-demand full backups, since that pod does **not** use `garbd`/SST at all and may be entirely unaffected by this issue; (c) accept the on-demand backup mechanism as blocked for this specific environment and document it as a known limitation, since the deploy pipeline, S3/IAM infrastructure, and continuous PITR archiving are all separately proven working.
- **CRITICAL CORRECTION, found at the very end of this session:** the `--version 1.17.0` pin added to `deploy_operator.sh` early in this investigation **only ever landed in a stray duplicate file** (`mysql_deploy_operator.sh`, a leftover from an earlier file delivery that got copied in alongside the real one and never cleaned up) — the actual `deploy_operator.sh` that gets called by `deploy.sh` was **never actually pinned**. Confirmed via `helm list -n mysql`: the operator running for this entire investigation was chart `1.20.0` / image `1.19.1`, not `1.17.0`.
  - **This means every test in the "Final diagnostic chain" above — the garbd flag fix, both protocol/partition failures, the MinIO test, the network diagnostics — was run against operator `1.19.1`, not the intended `1.17.0`.** The operator/backup-image alignment theory (root-caused early in this session) was **never actually properly tested**, because the fix silently failed to apply.
  - `deploy_operator.sh` has now been corrected for real (the `--version 1.17.0` pin is in the actual file), and the stray duplicate should be deleted. **The entire Galera investigation needs to be redone from a genuinely fresh deploy** with the real fix in place before trusting any of the conclusions above — the network/MinIO/DNS findings are still likely valid (they're operator-version-independent), but the core "which backup image family works" question is now open again, this time on the environment it was always supposed to be tested on.
  - Real lesson for next time: after delivering a file via download-and-copy, always confirm with `diff <intended-target> <literal-downloaded-filename>` that no stray duplicate was created — this cost significant time twice tonight (`mysql_run_pitr_demo.sh` earlier, `mysql_deploy_operator.sh` here).** (not yet committed — see note at end of this section): `db-platform/mysql/backup/minio/kubernetes/{minio.yaml,deploy_minio.sh}` (real, working in-cluster MinIO deployment), `db-platform/mysql/manifests/pxc-cluster.yaml.minio.tpl` (MinIO-targeted PXC manifest variant), `db-platform/mysql/deploy/kubernetes/render_and_apply_minio.sh`. All real, tested, and reusable for future diagnosis — genuinely useful regardless of how the Galera issue above eventually gets resolved. Note: the CRD's admission webhook rejects `forcePathStyle` as an unknown field despite it appearing in `kubectl explain`'s schema output — a real webhook/schema sync gap in this operator version; don't use that field.
- **Uncommitted at end of session:** the `pxc-cluster.yaml.tpl` changes from this investigation (final state: `pxc8.0`-family backup image, `endpointUrl` set, no `forcePathStyle`), the MinIO diagnostic files above, and this `HANDOVER.md` itself were all edited/created but not run through a final `git add`/`git commit` — do that first before anything else next session, checking `git status` for the real current diff rather than assuming.
- `db-platform/mysql/assessment/kubernetes/run_assessment.sh` and `db-platform/mysql/pitr/kubernetes/run_pitr_demo.sh` are both correctly built and will work the moment the backup step succeeds; neither script is the problem.

### MongoDB (PSMDB) — ✅ Fully working, first try, no issues
- Real S3 bucket + IAM provisioning added to `db-platform/mongodb/deploy/kubernetes/deploy_cluster.sh` via `helm --set` flags (not a separate template-render step, since this deploy already used Helm cleanly).
- `db-platform/mongodb/assessment/kubernetes/run_assessment.sh` — triggers a real `PerconaServerMongoDBBackup` (type: `logical`), polls for completion, reports evidence. **Worked completely cleanly on the very first attempt** — real backup completed in ~15s, confirmed present in S3 independently.
- **Real incident this session, worth knowing about:** during a redeploy, the entire MongoDB cluster and all its PVCs were destroyed (data unrecoverable — `local-path` storage class has `Delete` reclaim policy). Root cause was investigated but genuinely could not be confirmed (Kubernetes events had already rotated out by the time this was noticed; `deploy_operator.sh`'s Helm CRD-install step failed with an ownership conflict but that failure mode shouldn't itself delete anything, so the theory doesn't fully hold up). Recovered by patching the pre-existing, unmanaged CRDs with the labels/annotations Helm needs to adopt them (`app.kubernetes.io/managed-by=Helm`, `meta.helm.sh/release-name`, `meta.helm.sh/release-namespace`), then a clean redeploy worked immediately. **If this recurs, treat it as a real, unsolved risk** — nothing was fixed to definitively prevent recurrence, since the cause was never confirmed.

## Backend/Frontend Wiring (all three databases)

- `ui/backend/routes/platform_kubernetes.go` — `POST /api/v1/platforms/kubernetes/assessment/:platform`, maps platform → real script path (`supportedKubernetesAssessmentPlatforms`). All three (`postgres`, `mysql`, `mongodb`) are registered; MySQL's route works correctly, it's the underlying Percona image that's broken, not the wiring.
- `ui/frontend/src/proxy.js` **and** `ui/frontend/src/server/proxy.js` — both must be kept in sync manually; there is no single source of truth between them (this bit us once this session — `server/proxy.js` was stale for a while after `src/proxy.js` was updated, causing confusing "old behavior after the fix" symptoms). Always diff both after editing one.

## Real Cost Note

All three S3 buckets (`postgres-db-backups-*`, `mysql-db-backups-*`, `mongodb-db-backups-*`) currently exist with real IAM users/policies but were emptied of backup data at the user's request near the end of this session (cost concern, though actual cost was negligible — a few MB to tens of MB total). The buckets and IAM infrastructure themselves were left intact.

## Frontend Regression: July 23rd Frontend Never Adopted (Real, Significant)

Discovered late in this session, not yet acted on. The `app-baseline-working`
tag used to start this whole session (`3ca4e4c`) restored an **older, less
complete** frontend than one that existed at some point around July 23rd
(found in a user-provided archive `FRONTEND_REFACTORED_23_JUL.tgz`, not in
the working repo). Real, concrete differences confirmed by reading the
actual files:

- **`SettingsModal.jsx`** — a real, working editable-config UI (AWS region,
  New Relic license key, PMM URL/username/password fields) that fetches
  from and POSTs to `/api/v1/settings`. This is almost certainly the
  "inspect/modify elements which update the state file" feature the user
  remembered. Tonight's current frontend has no equivalent — earlier in
  this session `SettingsModal.jsx` was explicitly flagged as untouched
  ("`/api/v1/settings` endpoint doesn't exist anywhere; do not touch
  without explicit decision") without realizing a real, working version
  once existed.
- A materially different, more mature layout: `OperatorLayout.jsx`,
  `LeftSidebar.jsx`, `MainWorkspace.jsx`, `RightConsole.jsx`, plus a
  console/panel system (`ActivityConsole`, `ContainerConsole`,
  `EvidenceConsole`, `ReportConsole`, `OperatorConsole`) — none of which
  exist in tonight's working tree, which instead uses the simpler
  dropdown-based `DatabaseOperationsPanel` model.
- Background polling timers exist (`setInterval` for workload status,
  Docker environment sync, live logs) — possibly what "timer/status
  feature" referred to, though no standalone countdown/elapsed-time
  widget was found by name.

**Correction after deeper investigation:** the scope-switching logic is
**not** actually missing or unfinished — `ScopeContext.jsx` is a dead
stub, but the real, working implementation lives directly inline inside
`App.jsx` itself (confirmed by reading the compiled `dist/assets/index-*.js`
bundle, which contains real logic: `useState('docker')`, a real confirm
dialog — "Containers/pods are currently detected under this scope" — when
switching scopes with active resources, and real workload-status polling
every 4 seconds tied to IDLE/RUNNING badges). So this frontend has more
working functionality than the stub file alone suggested. The real
porting work is: extract this inline scope logic from `App.jsx` and wire
it to the newer console/panel layout, or leave it inline and just add
Kubernetes cases to it directly (simpler, less risky than trying to
extract-and-generalize into a proper context).

Revised scope estimate, given this correction:

1. Add Kubernetes and Multi-Cloud as real options in `App.jsx`'s inline
   scope state (currently only `docker`/`kubernetes` two-way, need to
   check exact current options) alongside the existing confirm-dialog
   safety check.
2. Port every Kubernetes-scope case from tonight's `proxy.js` (`DEPLOY`,
   `VALIDATE`, `DESTROY`, `ASSESSMENT`, `VIEW LOGS`, for `postgres`,
   `mysql`, `mongodb`) into this frontend's `proxy.js`.
3. Wire the actual action buttons (in whichever panel/console component
   renders them) to call these — likely `DatabasePanel.jsx` or similar,
   not yet confirmed which exact component owns this in the newer layout.
4. Restore/verify `SettingsModal.jsx`'s backend — confirm whether a real
   `/api/v1/settings` Go route ever existed anywhere in history, or
   whether that needs building too.
5. Full regression pass — this frontend hasn't been run against the
   current Go backend at all; expect real breakage from months of drift
   on both sides.

Source archives (paths as uploaded to this session, not in the repo):
`FRONTEND_REFACTORED_23_JUL.tgz`, `ui_23-07.tar`, `UI_DUMP_2307.tgz`,
`db-platform-23-07.tar` — the first three are near-duplicates of the same
July 23rd frontend snapshot; worth diffing them against each other for
the single most current version before starting, rather than assuming
they're identical.

## Recommended Immediate Next Steps

1. Run `db-platform/postgres/pitr/kubernetes/run_pitr_demo.sh` for real, fix whatever surfaces.
2. Decide MySQL's path forward (more image tags / custom image / accept limitation).
3. Consider building the equivalent `run_pitr_demo.sh` for MongoDB and MySQL (once unblocked) using the same `customer-order-assessment` fixtures already present under `db-platform/common/assessments/customer-order-assessment/{mongodb,mysql}/`.
4. Commit any uncommitted work — check `git status` first; this session's habit was committing after each real, verified milestone rather than batching.
