# Repository structure

What is in `runshore-core` and where to look. Generated 2026-12-24 at commit `15d4fe4f`; the file counts are
tracked files at that commit and will drift as the repository changes.

## Top-level layout

| Path | Tracked files | Purpose |
|---|---:|---|
| `.runshore-backups/` | 24 | Dated change backups from earlier work; kept for now, archive decision open |
| (root files) | 9 | README, LICENSE, VERSION, install prerequisites, third-party notices, release-candidate notes |
| `ai/` | 45 | Ask AI: read-only agent context builders, model list, telemetry, design notes |
| `ai-agent-readonly-suite/` | 1 | Placeholder README for the read-only agent suite |
| `apps/` | 4404 | Customer demo applications (Django, IDURAR, WordPress); includes third-party application source |
| `argocd/` | 6 | Argo CD bootstrap and validation (GitOps direction) |
| `common/` | 7 | Shared audit helpers |
| `db-platform/` | 237 | Per-database deploy, backup, restore, PITR, replication and assessment scripts (MySQL, PostgreSQL, MongoDB) and the shared assessment engine |
| `docs/` | 116 | Documentation: setup, architecture, runbooks, troubleshooting, engineering records, history |
| `inhouse/` | 9 | In-house database server and import helpers |
| `knowledge/` | 266 | Reviewed corpus that Ask AI and release bundles may read |
| `learning/` | 13 | LEARN lessons and curriculum |
| `observability/` | 182 | PMM, New Relic and Splunk deploy and registration, plus observability backup helpers |
| `platform/` | 280 | Environment orchestration: local K3s and AWS, Azure, GCP, Terraform, Helm, capabilities, provider code |
| `release-notes/` | 3 | Release and phase notes |
| `runtime/` | 28 | Runtime state and bundled test tools |
| `scripts/` | 53 | Installers, quality gate, release packaging, stack control |
| `setup/` | 16 | Guided first-time setup (Go) |
| `shared/` | 78 | Shared environment defaults, bash library, contracts and the local secrets store layout (secret values are git-ignored) |
| `support/` | 9 | Cloud cleanup checks and support utilities |
| `tests/` | 9 | Shell tests: install, platform operations, shared library, workload liveness |
| `tools/` | 377 | Check, build and support scripts (legacy and one-off tools); kept as is |
| `ui/` | 386 | React/Vite frontend and Go/Gin backend (API, execution runner, Ask AI tools, LEARN) |

## Things worth knowing

- **Third-party code.** `apps/` is mostly vendored application source (chiefly WordPress), which is why it has the most
  files. It is not RunShore code and keeps its own licences (`THIRD_PARTY_NOTICES.md`).
- **`tools/` is kept as is.** It holds legacy and one-off scripts and is deliberately not refactored in the current
  programme. Some names refer to removed features.
- **Secrets.** `shared/secrets/` is tracked only as a directory layout and bootstrap scripts. `*.env` files are
  git-ignored, and `tools/secure.sh` (a private backup tool) is git-ignored and never committed.
- **Backups.** `.runshore-backups/` holds dated change backups from earlier work. It is kept for now; whether to
  archive it is an open decision.
- **History and knowledge.** `docs/history/`, `knowledge/` and `release-notes/` keep their original text, including
  references to features since removed from `main`.
- **Sybase and SQL Server.** Not in `main`. See `docs/engineering/DECISION_RECORD_SYBASE_SQLSERVER_OUT_OF_MAIN.md`.

## Where things run

| Layer | Location | Language |
|---|---|---|
| UI | `ui/frontend` | React, Vite |
| API and execution runner | `ui/backend` | Go (Gin) |
| Environment orchestration | `platform/` | Bash, Terraform, Helm |
| Database operations | `db-platform/` | Bash, SQL |
| Observability | `observability/` | Bash, Python |
| Installers and release | `scripts/`, `setup/` | Bash, Go, PowerShell |

The UI never runs commands itself: each action is a backend API call that runs one orchestration script and records
its output (see `docs/architecture/platform-architecture.md`).
