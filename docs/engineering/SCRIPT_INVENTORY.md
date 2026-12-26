# Script inventory

What scripts the repository holds, where they live and how they were classified. Written 2026-12-26 at commit
`758eaefc`. Counts are tracked files, excluding `apps/` (vendored third-party application source). They drift as the
repository changes; regenerate them with the commands at the end.

**How this was made.** Counts come from `git ls-files`. Classification is a first pass from folder, file name and
dates in names. **Individual scripts were not read one by one**, so "legacy" below means "looks one-off or
superseded", not "proven unused". Nothing was removed on the strength of this list.

## Totals

| Type | Files |
|---|---:|
| Shell (`*.sh`) | 813 |
| Python (`*.py`) | 59 |
| PowerShell (`*.ps1`) | 4 |
| Go (`*.go`) | 306 |
| Test-like shell scripts (`*_test.sh`, `test_*.sh`, `tests/*.sh`) | 36 |

## Maintained product code

| Folder | Shell | Other | Purpose |
|---|---:|---|---|
| `platform/cloud` | 100 | | Per-cloud orchestrators (AWS, Azure, GCP) and Kubernetes bootstrap, deploy, destroy, verify |
| `platform/lib` | 48 | 7 Python | Shared orchestration library (pre-flight, cloud checks) |
| `platform/local` | 9 | | Local K3s deploy and control |
| `platform/provider` | 12 | | Provider helpers (AWS, Azure, GCP, Oracle) |
| `db-platform/postgres` | 59 | | PostgreSQL deploy, workload, backup, restore, PITR, validation |
| `db-platform/mysql` | 35 | | MySQL deploy, workload, backup, PITR, assessment |
| `db-platform/mongodb` | 21 | | MongoDB deploy, workload, backup, assessment |
| `db-platform/common` | 9 | 7 JS | Shared assessment engine and checks |
| `observability/newrelic` | 44 | 5 Python | New Relic deploy and registration |
| `observability/pmm` | 31 | 3 Python | PMM deploy, registration, dashboards |
| `observability/splunk` | 32 | 4 Python | Splunk deploy, registration |
| `shared/` | 39 | | Shared bash library, bootstrap, environment, AWS and secrets helpers |
| `ui/backend` | 2 | 235 Go | API, execution runner, Ask AI, LEARN |
| `ui/frontend` | 0 | 104 JS | React frontend |
| `setup/` | 5 | 9 Go | Guided first-time setup |
| `ai/` | 12 | 1 Python, 2 Go | Ask AI context builders and validation |

## Installers, release and runtime

| Path | Purpose |
|---|---|
| `scripts/install/install_prereqs_linux.sh`, `check_prereqs.sh`, `uninstall_prereqs_linux.sh` | Linux prerequisite install and check, pinned in `versions.env` |
| `scripts/install/install_prereqs_macos.sh`, `macos_lima.sh`, `linux_host.sh` | macOS (Lima) and Linux host entry points |
| `scripts/install/windows/` | Windows installer and app (PowerShell, Inno Setup) |
| `scripts/install/aws_installer_test.sh`, `mongodb_installer_test.sh` | Tests for the verified AWS CLI and MongoDB tools installs |
| `scripts/install/runshore_service_linux.sh` | Boot service `runshore-stack.service` |
| `scripts/runtime/manage-stack.sh`, `stop_inflight.sh` | Start, stop, reset and status of the stack |
| `scripts/maintenance/` | `tei_control.sh`, `free_disk_space.sh`, port-forward test |
| `scripts/release/` | Package, knowledge bundle, RAG index, image publishing, install tests |
| `scripts/ci/quality_gate.sh` | Release quality gate |

## Tests

36 shell tests are spread across `tests/`, `scripts/`, `shared/tests`, `tools/tests` and per-area folders. The
verification run (`VALIDATION_EVIDENCE.md`) gave 41 passes on the Mac and 42 on Lima, with 2 NOT RUN on each (they
need a release tarball). Go tests run under `ui/backend` and `ai/`; frontend tests under `ui/frontend/tests`.

## Legacy and one-off candidates (not removed)

| Where | What | Why it looks legacy |
|---|---|---|
| `tools/` (377 files) | Check, inspect, fix and audit scripts | Kept as is by decision. Many have dates in their names (for example `*-20261209.sh`) or are single-purpose fixes |
| `tools/ui/payload/` (110 files) | Edit payloads (`edits.py` and helper scripts) | One-off change payloads |
| `tools/rag-m1-*`, `rag-m2-*`, `rag-m3-*` | RAG milestone scripts | Milestone steps, superseded by the release scripts |
| `tools/orchestrator_*` | Per-cloud orchestrator wrappers | Possible overlap with `platform/cloud/*/orchestrator` (not compared) |
| `tools/activate_sybase.sh` | Sybase helper | Sybase is not in `main`; left in `tools/` on purpose |
| `scripts/fix_registration_*.py`, `build_rep2.sh`, `build_rep3.sh`, `collect_backend_orchestrator.sh`, `create_platform_dispatchers.sh` | One-off refactor and migration helpers | Names suggest completed one-off work |
| `ai/audit_docker_scripts (1).sh`, `ai/md/* (1).md`, `* (2).md` | Duplicate copies | Browser-style duplicate names beside the originals |
| `.runshore-backups/` (24 files) | Dated change backups | Keep or archive decision open |

Do not delete or merge any of these merely because they look similar. Each needs its callers checked first
(`git grep` for the name, the quality gate and the release packaging).

## Open items

- A per-script classification (owner, caller, last used) is not done; this inventory is folder-level.
- The empty `docs/architecture/platform-architecture.md` is noted in `PLATFORM_ARCHITECTURE.md`.
- Sybase text remains in `tools/`, `docs/`, `knowledge/` and test fixtures by decision.

## Regenerate the counts

```
git ls-files | grep -v '^apps/' | grep -c '\.sh$'
git ls-files | grep -v '^apps/' | awk -F/ '{print $1"/"$2}' | sort | uniq -c | sort -rn
git ls-files | grep -E '(_test\.sh|/test_[^/]*\.sh|^tests/.*\.sh)$' | grep -vc '^apps/'
```
