# Continue: Hardcoded-Path Cleanup → Docker/Kubernetes Deployment Testing

Paste this as the opening message of a fresh session on `platform-orchestration-next` to pick up exactly where the previous one left off.

## Context

Long prior session covered, in order: EKS deploy/destroy script fixes,
the state-file pattern (now writing real `runtime/state.env` for
Postgres/MySQL/MongoDB on successful deploy), observability registration
wiring for Kubernetes/Multi-Cloud (PMM+MySQL and New Relic+Postgres
confirmed safe scripts; PMM+MongoDB is brand-new code, never live-tested),
a full git safety pass and the repo's first real commit (957 files,
sanitized — a licensed Sybase vendor binary tree and a live AWS key were
both caught and removed before it went anywhere), an AWS key rotation
incident (resolved), and — most recently — a `db-platform/*/tools/`
folder audit that found and removed several genuinely broken, dead
scripts (stale pre-rename repo paths, references to files/folders that
never existed).

That last audit surfaced a broader pattern: **hardcoded
`${HOME}/platform-orchestration/` paths** (missing the `-next` suffix
from the repo's actual current name) instead of the correct, portable
`SCRIPT_DIR`/`ROOT_DIR` self-location pattern every working script in
this repo uses. A full repo-wide grep for this found 13 files. That
cleanup is IN PROGRESS, not finished — this prompt exists to finish it.

## Task 1 — Finish the hardcoded-path cleanup

Full grep already run:
```bash
grep -rln "HOME}/platform-orchestration/" . --include="*.sh" 2>/dev/null | grep -v "^./.git"
```

Results split into two buckets:

**Bucket A — confirmed real, populated folders (deploy/kubernetes,
backup, validation, pitr, workload). Read each file's full content
before fixing (depth varies, so the ROOT_DIR walk-up count differs per
file — don't assume one fix fits all):**
- `db-platform/postgres/deploy/kubernetes/configure_postgresql_observability.sh`
- `db-platform/mysql/deploy/kubernetes/validate_postgres_teardown.sh` (already read in full in the prior session — just needs the fix applied, no need to re-read)
- `db-platform/postgres/workload/teardown_postgresql_testing.sh`
- `db-platform/postgres/pitr/destroy/destroy_pitr_test_data.sh`
- `db-platform/postgres/pitr/destroy/destroy_pitr_clone.sh`
- `db-platform/postgres/pitr/validation/validate_pitr_clone.sh`
- `db-platform/postgres/backup/create_postgresql_backup.sh`
- `db-platform/postgres/validation/validate_postgresql_replication.sh`

Correct fix pattern (adjust the `../../..` depth to match each file's
actual location):
```bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
source "${ROOT_DIR}/shared/env/platform.env"
```

**Bucket B — names suggest one-off historical migration scripts, not
live lifecycle code. UNRESOLVED — ask directly before spending effort
here, don't assume either way:**
- `shared/secrets/bootstrap/create_pxc_system_secrets.sh`
- `shared/scripts/fix_mysql_structure.sh`
- `shared/scripts/remove_mysql_numeric_prefixes.sh`
- `shared/scripts/remove_mysql_prefixes.sh`
- `shared/scripts/fix_mysql_bootstrap_prefixes.sh`

If confirmed one-off/already-run: no fix needed, optionally delete. If
still live: same fix as Bucket A, after reading full content first.

## Task 2 — Confirm prior cleanup actually landed

These were shipped in the prior session but never confirmed applied —
verify before assuming done:
```bash
ls db-platform/postgres/tools/     # expect only connect_postgres.sh
ls db-platform/mysql/tools/        # expect only connect_mysql.sh
grep -n "BOOTSTRAP_ROOT\|DESTROY_ROOT\|VALIDATION_ROOT" shared/env/postgres.env shared/env/mysql.env shared/env/mongodb.env
# expect no matches — all three should be stripped of these dead variables
```

## Task 3 — THEN proceed to Docker/Kubernetes deployment testing

This is the actual goal Task 1/2 exist to unblock. Test in this order:

**Docker Host Mesh** — re-verify Postgres/MySQL/MongoDB deploy/validate/destroy
still work cleanly (proven earlier in the prior session, but re-confirm
given how much has changed since).

**Kubernetes Cluster Mesh (local, Docker Desktop)**:
- Confirm context: `kubectl config current-context` → should be `docker-desktop`
- Confirm node healthy: `kubectl get nodes`
- Confirm metrics-server ready (local clusters need `--kubelet-insecure-tls`,
  already live-patched once this session — verify it survived any restart):
  `kubectl get pods -n kube-system -l k8s-app=metrics-server`
- **Postgres — the actual unfinished thread from the prior session.**
  `BOOTSTRAP_ROOT` was fixed in `shared/env/postgres.env`, but the retry
  deploy was never confirmed completed. Retry it first:
  UI → Kubernetes Cluster Mesh scope → Postgres → Deploy.
- MySQL — already confirmed working locally multiple times; use as the
  known-good baseline if anything about Postgres looks wrong.
- MongoDB — never tested against local Kubernetes at all yet (only
  tested against EKS). Genuinely new ground.

**Then, once databases are up locally: observability registration
testing** — PMM+MySQL and New Relic+Postgres are wired with confirmed-safe
scripts; PMM+MongoDB is brand-new code (mirrors the proven MySQL pattern,
but its `pmm-admin add mongodb` CLI flags have never actually executed).
Deploy PMM and New Relic to the local cluster, then test Register for
all three combinations.

**Resource note:** Docker Desktop's memory limit was raised from 6.5GB
during the prior session to accommodate this testing — confirm it's
still set appropriately before deploying anything heavy (MySQL+PMM is
the heaviest combination; New Relic+Postgres is lighter).
