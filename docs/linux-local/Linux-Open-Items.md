# Open items – Linux / WSL2

*docs/linux-local/Linux-Open-Items.md · 2026-11-18*

## A. Linux work (this branch), in order

| # | Item | Notes |
|---|---|---|
| 0 | **Install indicator in the UI** | Show which install the UI is running on – **macOS (Mac repo)**, **Linux VM (linux-k3s)** or **Windows WSL2 (wsl-k3s)** – with host, branch and commit, e.g. a badge next to ENVIRONMENT/SCOPE. Backend reports it (OS, WSL detection via `/proc/version`, Lima via hostname/`/etc/os-release`, `git` branch + short commit); same code on all three, so the Mac shows it too |
| 0 | Host indicator in the UI | Top bar shows which machine/repo is answering: MAC, LINUX (VM) or WINDOWS (WSL2), with the git branch – being added now |
| 1 | Windows WSL2 install | `Linux-Windows-WSL2-Plan.md` – new instance `RunShore-Ubuntu-24.04`; minikube and Docker removed; frontend/backend fixes on `wsl-k3s` |
| 2 | PostgreSQL tests under load | Start the workload, then Failover and Assessment, so Insights records "resilience under load" |
| 3 | Chrome/UI loses the proxy after a VM or stack restart | Open: empty scope row, no pods, spinning tab while the VM answers. Capture DevTools Network (filter 9999, All) on a fresh load |
| 4 | MySQL on k3s | The MinIO image for MySQL is built with Docker today. Needs a Docker-free route (containerd builder – nerdctl + BuildKit – or a published, digest-pinned image) and must use `platform/lib/local_cluster.sh` |
| 5 | MongoDB on k3s | Same image path check; PSMDB operator on k3s |
| 6 | Sybase on k3s | Builds its own image from the client-supplied SAP installer – same builder question; SAP software is never shipped or downloaded by RunShore |
| 7 | Splunk and New Relic on k3s | Not tested yet |
| 8 | RunShore as a service in the VM | Today it is started detached by a script; a systemd user service would survive VM restarts |
| 9 | Move reusable VM scripts into the repo | `runshore_vm_backup.sh`, `runshore_vm_status.sh`, `runshore_use_vm_stack.sh` → `tools/linux-vm/` with output in the repo's folders |
| 10 | Guard in the Mac `manage-stack.sh` | Refuse to force-kill a port held by `limactl` |
| 11 | Setup wizard redraw | Menu drawn 4 times over `limactl` (cosmetic) |
| 12 | Client-app config generation, CLIENT kubeconfig scope | Later phase |
| 13 | Mac disk clean-up to 500 GB free | `runshore_mac_disk_report.sh` written, not run |

## B. App improvements parked for later (affect the Mac too)

| # | Item |
|---|---|
| 1 | Diagnostics returns ~730 KB of text; the browser struggles. Show a summary, keep the full text in the evidence file |
| 2 | Insights report is produced but not shown in the UI after a run |
| 3 | Workloads monitor says pgbench "runs from this machine"; it runs inside the PostgreSQL pod |
| 4 | Proxy polls every scope's context (eks/aks/gke) even when not configured – log noise |
| 5 | `/api/inventory` defaults to Docker; errors on hosts without Docker (unused by the UI) |
| 6 | CNPG native Barman Cloud backup is deprecated (removed in CNPG 1.32) – migrate to the Barman Cloud Plugin for local and cloud together |
| 7 | `postgres` namespace "missing last-applied-configuration" warning on deploy (cosmetic) |
