# Kubernetes Structure Standardization — Design Doc

Status: **Design only. No files have been moved or changed.**
Do not execute against this doc without first resolving the Open
Questions section — several conclusions here are evidence-based but
not yet 100% confirmed by reading every file involved.

---

## 1. Why this exists

Across one session's worth of live testing (Postgres, MySQL, MongoDB, all
deployed and destroyed multiple times against both EKS and local
Kubernetes), three separate real bugs traced back to the same root cause:
inconsistent folder/variable conventions across the three platforms,
each copy-pasted from a shared template and then drifted independently.

- `BOOTSTRAP_ROOT="${RESOURCE_ROOT}/bootstrap"` — a folder that never
  existed for Postgres, MySQL, or MongoDB. Only Postgres's `deploy.sh`
  actually read it, so only Postgres broke — but the same dead line sat
  unnoticed in all three env files.
- `DESTROY_ROOT` / `VALIDATION_ROOT` / `BACKUP_ROOT` / `RESTORE_ROOT` /
  `PITR_ROOT` — declared identically in all three env files, but only
  actually *read* by two files total (`db-platform/postgres/tools/
  destroy.sh` and `db-platform/postgres/tools/validate.sh`), confirmed
  via a real repo-wide grep. Everywhere else, dead.
- Every platform has **two separate `destroy.sh` files** —
  `deploy/kubernetes/destroy.sh` (confirmed: this is the one
  `tools/orchestrator_destroy_platform.sh` actually calls, for all three
  platforms) and `tools/destroy.sh` (not called by the orchestrator —
  status otherwise unconfirmed, see Open Questions).

None of this is hypothetical — every line above is either a bug fixed
live tonight or a finding confirmed via a real grep against the actual
repo.

---

## 2. Confirmed current state (per platform)

| Concept | Postgres | MySQL | MongoDB |
|---|---|---|---|
| Deploy (docker) | `deploy/docker/deploy.sh` | `deploy/docker/deploy.sh` | `deploy/docker/deploy.sh` |
| Deploy (kubernetes) | `deploy/kubernetes/deploy.sh` → `deploy_cnpg_operator.sh` + `deploy_postgresql_platform.sh` | `deploy/kubernetes/deploy_operator.sh` + `deploy_cluster.sh` | `deploy/kubernetes/deploy.sh` → `deploy_operator.sh` + `deploy_cluster.sh` |
| Destroy (**orchestrator-wired**) | `deploy/kubernetes/destroy.sh` | `deploy/kubernetes/destroy.sh` | `deploy/kubernetes/destroy.sh` |
| Destroy (**tools/, NOT orchestrator-wired**) | `tools/destroy.sh` (reads `DESTROY_ROOT`) | `tools/destroy.sh` (unread — doesn't use the env var) | **no `tools/destroy.sh` — `tools/` is empty** |
| Validate (top-level folder) | Real, populated (`validation/validate_connectivity.sh` etc.) | **doesn't exist** | **doesn't exist** |
| Validate (tools/) | `tools/validate.sh` (reads `VALIDATION_ROOT`) | `tools/validate.sh` (unread) | **no `tools/validate.sh`** |
| `BOOTSTRAP_ROOT` | Was dead, now fixed | Declared, never read | Declared, never read |
| `BACKUP_ROOT` | Points at a real, populated folder | Points at a real, populated folder | Points at a real, populated folder |
| `RESTORE_ROOT` | Points at a real, populated folder (with its own nested `destroy/`+`validation/`) | Points at a real, populated folder | Points at a real folder, but **empty** — no files |
| `PITR_ROOT` | Points at a real, populated folder | N/A — variable doesn't exist | N/A — variable doesn't exist |

**MongoDB is the outlier** — it's missing the `tools/` scripts entirely
(the folder exists but is empty), and its `restore/` folder, while
present, has nothing in it. Worth knowing whether that's an intentional
gap (MongoDB genuinely doesn't need these) or an incomplete port from
whatever the other two were copied from.

---

## 3. Proposed canonical structure

One shape, applied identically to `postgres/`, `mysql/`, `mongodb/`:

```
db-platform/<platform>/
├── deploy/
│   ├── docker/       deploy.sh, destroy.sh, validate.sh, runtime.env
│   └── kubernetes/   deploy.sh (+ any sub-scripts), destroy.sh, validate.sh
├── backup/           (already consistent — leave as-is)
├── restore/           (already consistent — leave as-is, MongoDB's emptiness is a separate question, not a structural one)
├── pitr/              (Postgres-only today — confirm whether MySQL/MongoDB are meant to have this eventually, or if PITR is a Postgres-specific concept here)
├── shared/env/<platform>.env   (stripped of dead variables — see §4)
└── tools/            connect_<platform>.sh ONLY — destroy.sh/validate.sh
                       here are being retired (see §4), since the
                       orchestrator never calls them and having two
                       destroy.sh per platform is the exact ambiguity
                       that makes "which one actually runs" a real
                       question instead of an obvious one.
```

**Key decision this proposes:** kill the second `destroy.sh`/`validate.sh`
pair under `tools/` entirely, rather than trying to keep two parallel
paths in sync forever. `deploy/kubernetes/destroy.sh` is the one thing
that's unambiguously real — it's what the orchestrator calls, what the
UI's Destroy button triggers, and what's been live-tested tonight for
all three platforms. `tools/destroy.sh` existing alongside it is what
created the ambiguity in the first place.

---

## 4. Migration steps (once Open Questions are resolved)

1. **Read `db-platform/postgres/tools/destroy.sh` and `tools/validate.sh`
   in full** — confirm exactly what they do, and whether anything
   outside the orchestrator (a human running them directly, a doc
   referencing them) currently relies on them.
2. **Read `db-platform/mysql/tools/destroy.sh` and `tools/validate.sh`**
   — same question. Since these don't reference the dead env vars,
   confirm how they build their paths instead (likely `SCRIPT_DIR`/
   `ROOT_DIR`, same pattern as everything else fixed tonight).
3. **Decide MongoDB's empty `tools/` folder** — build the missing pair
   to match, or remove the empty folder as intentional (MongoDB doesn't
   need a separate CLI-convenience destroy/validate).
4. **If `tools/destroy.sh`/`validate.sh` are confirmed safe to retire**:
   remove them, remove `DESTROY_ROOT`/`VALIDATION_ROOT` from all three
   env files (now genuinely unused everywhere), keep `BACKUP_ROOT`/
   `RESTORE_ROOT`/`PITR_ROOT` (real, in use).
5. **If they're NOT safe to retire** (something depends on them): instead
   make `deploy/kubernetes/destroy.sh` the one both the orchestrator AND
   `tools/destroy.sh` call internally — one real implementation, one
   thin wrapper if a separate CLI entrypoint is genuinely wanted. Never
   two independent implementations of the same action again.
6. **Update `SETUP.md`** once the shape is final, so a future reader
   sees one consistent structure, not the drifted one this doc exists
   to fix.

---

## 5. Open questions — RESOLVED

**Confirmed by directly reading all four files:**

- `postgres/tools/destroy.sh` — **broken.** Calls `"${DESTROY_ROOT}/destroy_postgres.sh"`. No top-level `destroy/` folder exists for Postgres; this file has never existed anywhere in this repo.
- `postgres/tools/validate.sh` — **broken.** Calls `"${VALIDATION_ROOT}/validate_postgresql_stack.sh"`. `validation/` is real, but its four actual files (`validate_connectivity.sh`, `validate_logs.sh`, `validate_postgresql_metrics.sh`, `validate_postgresql_replication.sh`) don't include this one.
- `mysql/tools/destroy.sh` — **broken twice.** `source "${HOME}/platform-orchestration-next/shared/env/platform.env"` references the old, pre-rename repo path — fails immediately, before ever reaching the second bug (calling `destroy/destroy_mysql.sh`, a folder/file that also doesn't exist).
- `mysql/tools/validate.sh` — **doesn't exist.**
- `postgres/tools/connect_postgres.sh` — **real and working.** Confirms `tools/` has a legitimate purpose (manual `connect_*.sh` diagnostic helpers) — just not for destroy/validate, which were dead weight.
- MongoDB's empty `tools/` folder — now makes sense in this light: it was never incomplete, it just never had the broken destroy/validate pair the other two accumulated. Nothing to fix there.

**Conclusion: retire `tools/destroy.sh` and `tools/validate.sh` everywhere they exist.** This is no longer a judgment call weighing "possible legacy escape hatch" against "orchestrator-wired path" — there's no working behavior in these files to preserve. Keep `connect_*.sh` pattern (already exists for Postgres and MySQL; worth building for MongoDB for consistency, low priority).

---

## 6. What this doc deliberately does NOT do

- Does not touch anything Docker-scoped — that layer wasn't part of
  tonight's findings and isn't implicated in any of the bugs above.
- Does not propose changing `deploy/kubernetes/*` internals — those are
  the confirmed-working, live-tested paths. This is about removing the
  *second*, ambiguous path, not changing the real one.
- Does not execute anything. This is the plan; execution is a separate,
  deliberate next step once §5 is answered.
