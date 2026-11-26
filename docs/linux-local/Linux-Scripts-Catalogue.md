# Scripts used for the Linux rebuild

*docs/linux-local/Linux-Scripts-Catalogue.md · 2026-11-18*

All of these are run on the **Mac** from `~/Downloads` as `bash "$(ls -t ~/Downloads/<name>.sh | head -1)"`. They log to the Mac repo `logs/` and copy their output to the clipboard. Change scripts back up first, test, restore on failure, and ask "(Type y and Enter …)" before committing. The repository changes themselves are in git on branch `linux-k3s`; the scripts are the record of how they were made.

## Build and sync

| Script | Kind | Purpose |
|---|---|---|
| `runshore_stage0_audit.sh` | read-only | Audit of the Mac repo, disk, tools and old copies before the rebuild |
| `runshore_linux_vm_build.sh` | builds | Lima VM `runshore-linux` – actions `build`, `resume`, `setup`, `status`, `stop`. Sync and secret gates run before any delete |
| `runshore_vm_sync_extras.sh` | change + commit | Copies git-ignored tools/, knowledge/, docs/reference/knowledge/ into the VM repo and tracks them; sets the default scope to kubernetes |
| `runshore_vm_backup.sh` | backup | Mirror `~/RunShore-Safe-Backups/runshore-linux.git` + dated, verified bundle (keeps 10) |

## Changes (each one commit on `linux-k3s`)

| Script | Commit | Change |
|---|---|---|
| `runshore_vm_hide_docker_setup.sh` | `89e77a7` | Setup program: Docker tile hidden, providers renumbered, tests updated (`TestUIDockerIsHidden`) |
| `runshore_vm_stageA_local_k3s.sh` | `2639c5e` | Local Kubernetes on Linux/WSL = k3s (scopes.json, resolve_scope, preflight, proxy, Go scope manager, `platform/local/k3s/*`) |
| `runshore_vm_stageB_postgres_pmm.sh` | `dffc33c` | `platform/lib/local_cluster.sh` + tests; PostgreSQL MinIO deploy uses it |
| `runshore_vm_teardown_idempotent.sh` | `8a20408` | Clean start idempotent on k3s |
| `runshore_vm_inprogress_labels.sh` | `433c2fc` | UI in-progress labels |
| `runshore_vm_docs_linux.sh` | (this set) | Adds the docs/linux-local documentation set and a troubleshooting section |

## Diagnosis (read-only unless stated)

| Script | Purpose |
|---|---|
| `runshore_vm_status.sh` | VM resources, k3s nodes/pods/volumes, warning events, RunShore status, newest execution logs, results ledger |
| `runshore_vm_pmm_probe.sh` | Backend/proxy logs, then (after y) sends the PMM deploy request from inside the VM and follows it live |
| `runshore_mac_ui_path_check.sh` | Who owns 5173/9999/8080 on the Mac; harmless PMM validate from the Mac side |
| `runshore_use_vm_stack.sh` | Makes the browser use RunShore in the VM: stops a Mac copy only if it holds the ports (after y, never Lima), starts the VM if needed, starts RunShore **detached**, confirms the forwards |
| `runshore_vm_diag_insights_probe.sh` | Newest Insights log, Diagnostics through the proxy with timing, proxy log |
| `runshore_context_check.sh` | Shows kube contexts and which one RunShore resolves |

## Earlier, related

| Script | Purpose |
|---|---|
| `runshore_free_5173_launch.sh` | Frees port 5173 and launches the Mac app |
| `runshore_laptop_mongo_scale1.sh`, `runshore_laptop_mongo_tunnel.sh` | Laptop (WSL minikube) MongoDB scaled to one member; SSH tunnel to it on Mac port 27018 |
| `runshore_wsl_check.sh` | Read-only readiness check of Ubuntu in WSL on the laptop |
| `runshore_wsl_ubuntu2404.sh` | Imports Ubuntu 24.04 into WSL beside 18.04; systemd on; `.wslconfig` memory = RAM − 3 GB, swap 4 GB |
| `runshore_wsl_install_all.sh`, `runshore_wsl_minikube.sh`, `runshore_wsl_redeploy.sh`, `runshore_wsl_teardown.sh` | The earlier (minikube) WSL install – superseded by the k3s plan |
| `runshore_mac_disk_report.sh` | Mac disk report (target 500 GB free) – not run yet |

## Obsolete – do not run

`runshore_laptop_mongo_native.sh`, `runshore_k3s_installer_change.sh`, `runshore_lima_linux_setup.sh` (replaced by the scripts above).
