# r5 phase 1: knowledge corpus boundary

Base: r4 consumer candidate. Missing sources were looked up in the development repo at 8014be33 (read only) and scanned.
A file is copied only when the scan finds no secret-like text, private path, LAN address or development-only command (docker run/exec/build, minikube).
Held files keep their manifest line, commented out. They need a customer-safe version from the owner; no replacement text was written.

Counts: kept 27, copied 9, held 15, manifest sources 51.

## Copied from the development repo

| File | Result |
|---|---|
| `docs/repo-sync/README.md` | clean scan; 3783 bytes |
| `docs/windows-wsl/Windows-WSL2-Runbook.md` | clean scan; 10615 bytes |
| `docs/history/2026-W48-linux-windows-install-and-v2.6.1.md` | clean scan; 22007 bytes |
| `docs/troubleshooting/2026-10-09/02-validate-doubled-path-gcp-azure.md` | clean scan; 1957 bytes |
| `docs/troubleshooting/2026-10-09/03-validate-not-deployed-clouds.md` | clean scan; 3058 bytes |
| `docs/troubleshooting/2026-10-09/04-log-header-status-running.md` | clean scan; 2004 bytes |
| `docs/troubleshooting/2026-10-09/07-deploy-identity-check.md` | clean scan; 3014 bytes |
| `docs/troubleshooting/2026-10-09/08-gcp-cost-checks.md` | clean scan; 1841 bytes |
| `docs/troubleshooting/2026-10-09/09-operator-lessons.md` | clean scan; 2202 bytes |

## Held (not in the package until resolved)

| File | Why |
|---|---|
| `docs/architecture/platform-architecture.md` | empty in the dev repo too |
| `docs/deployment-guides/aws-kubernetes-deployment.md` | empty in the dev repo too |
| `docs/deployment-guides/newrelic-deployment.md` | empty in the dev repo too |
| `docs/deployment-guides/postgresql-deployment.md` | empty in the dev repo too |
| `docs/runbooks/disaster-recovery-runbook.md` | dev command x1 (lines 17) |
| `docs/runbooks/platform-rebuild-runbook.md` | empty in the dev repo too |
| `docs/history/2026-W47-environments-and-repo-sync.md` | dev command x1 (lines 24) |
| `docs/design-decisions/build-observe-scopes.md` | dev command x1 (lines 16) |
| `docs/troubleshooting/common-failures.md` | empty in the dev repo too |
| `docs/troubleshooting/2026-10-09/00-INDEX.md` | dev command x2 (lines 4,30) |
| `docs/troubleshooting/2026-10-09/05-validate-not-deployed-kubernetes-docker.md` | dev command x11 (lines 2,12,14,15,...) |
| `docs/troubleshooting/2026-10-09/06-validate-exit-85-strict-mode.md` | dev command x6 (lines 14,22,25,34,...) |
| `docs/troubleshooting/mongodb-data-ownership-incident.md` | dev command x14 (lines 66,88,101,102,...) |
| `docs/troubleshooting/postgres-otel-blocks-read-splunk-runbook.md` | dev command x4 (lines 139,151,152,157) |
| `docs/troubleshooting/sybase-splunk-telemetry-issues.md` | dev command x2 (lines 28,43) |
