# Windows (WSL2) – Requirements and Plan

*docs/linux-local/Linux-Windows-WSL2-Plan.md · 2026-11-18 · status: planned, not started*

## 1. Goal

Run the Linux repository on the Windows laptop in **its own, new Ubuntu VM** – a fresh WSL2 instance used only for RunShore, the same way the Mac has its own Lima VM. Inside it: **k3s (containerd) → RunShore**, with the browser on Windows at `http://localhost:5173`. **minikube and Docker are removed from the laptop as part of the install**; nothing of the old minikube/Docker set-up is used. Prove it with the same tests as the Linux VM (k3s deploy, PMM, PostgreSQL deploy/register/failover/replication/PITR/workload/Insights).

On Windows 10 Home there is no Hyper-V Manager, so "a new Ubuntu VM" means a new WSL2 distribution (WSL2 itself runs each distribution in a lightweight VM). Working name: **`RunShore-Ubuntu-24.04`**.

WSL2 reports `uname -s = Linux`, so `resolve_scope.sh`, the preflight, the proxy and the Go backend already choose k3s. Where the frontend or backend need changing for Windows/WSL2 (for example how ports are bound and reached from the Windows browser, or paths and service start-up), the change is made on the `wsl-k3s` branch with the usual back-up → test → restore-on-failure → y-to-commit method, and merged back into `linux-k3s`.

## 2. Requirements

### Windows host

| Requirement | Laptop today | Action |
|---|---|---|
| Windows 10 2004 (build 19041) or later, or Windows 11, with WSL2 | Windows 10 Home | Check `winver`. Windows 10 is past Microsoft's end of support (14 Oct 2025): acceptable for a test machine, stated in the evidence |
| Current WSL (Store version, systemd support) | WSL2 in use | `wsl --update`, then `wsl --version` |
| RAM 8 GB; WSL limit in `%USERPROFILE%\.wslconfig` | memory 5 GB, swap 4 GB | Keep (applies to all WSL instances); raise to 6 GB only if PMM + PostgreSQL do not fit – your call |
| Disk ≥ 30 GB free for the new instance | to check | Checked by the audit |
| Chrome on Windows | yes | – |
| SSH from the Mac for scripted steps | `<win-user>@192.0.2.10` | Keep – all steps run from the Mac, like the VM work |
| Windows ports 5173, 9999, 8080 free | to check | Checked by the audit; WSL2 forwards `localhost` to Windows |

### What is removed

| Item | Where | How |
|---|---|---|
| minikube cluster (runs psmdb / MongoDB, 1 member) and minikube binary | existing `Ubuntu-24.04` instance | `minikube delete`, then the repo's uninstaller (`scripts/install/uninstall_prereqs_linux.sh`) for minikube |
| Docker Engine (inside WSL) | existing `Ubuntu-24.04` instance | the repo's uninstaller for Docker (packages, service, group) |
| Docker Desktop (if installed on Windows) | Windows | Uninstall from Windows Settings – the audit reports whether it exists |
| The old extracted release `/home/<win-user>/platforrm-db-ob-release_v1` (not git) | existing `Ubuntu-24.04` instance | Archived to a dated tar (kept), then removed |
| The old WSL instances (`Ubuntu-24.04`, `Ubuntu 18.04`) | Windows | Optional, separate decision: `wsl --unregister` deletes everything inside. Default: keep them, stopped |

Every removal shows what it will remove and waits for **"(Type y and Enter. Do not paste other commands while this waits.)"**. Any data you want to keep from the minikube MongoDB is exported first, only if you ask.

### Inside the new instance (`RunShore-Ubuntu-24.04`)

| Requirement | How |
|---|---|
| Ubuntu 24.04 official WSL image, checksum verified | Same method as `runshore_wsl_ubuntu2404.sh`: download on the Mac, SHA256 check, copy, `wsl --import` |
| systemd as init (`/etc/wsl.conf` `[boot] systemd=true`), default user | Written at import – k3s's installer needs a service manager |
| Tools: git, jq, curl, python3, Go, Node.js, kubectl (upstream), Helm, k3s | The setup program / `scripts/install/install_prereqs_linux.sh` (kubernetes group) – Docker and minikube are **not** installed (they are opt-in only) |
| Git clone of the repo on branch `wsl-k3s` | From a bundle of `linux-k3s` (see §4) |
| Secrets present by name only | Git-ignored env files (e.g. `shared/env/pmm.env`) copied by name, never through git; API keys re-entered in ADMIN |

## 3. Known risks

- **Memory.** 5 GB for WSL is tight for PMM (~1–1.5 GB), three PostgreSQL instances, MinIO, the CNPG operator, k3s and RunShore. Removing minikube/Docker and keeping the old instances stopped frees the most. One database at a time.
- **iptables.** k3s on WSL2 has known `iptables-restore`/`ip6tables-restore` failures on some kernels. The install runs `k3s check-config`; the fixes are a WSL kernel update or `iptables-legacy`.
- **Browser → WSL ports.** RunShore binds 127.0.0.1 (backend) and listens on 5173/9999 inside the instance; WSL2 forwards these to Windows `localhost`. If a port is not reachable from Windows, this is the first frontend/backend change to make (bind address / forwarding).
- **Starting RunShore over SSH.** Same as the VM: start it detached (`setsid nohup … &`) or from an open WSL terminal.
- **`wsl --shutdown` / laptop sleep** stops k3s and RunShore; k3s comes back with systemd, RunShore must be started again (a systemd user service is an open item).

## 4. Repository

A **separate clone on the laptop, on its own branch**, so it keeps the same history and can be merged back:

1. On the Mac: a fresh bundle of the VM repo (`runshore_vm_backup.sh` makes one) is copied to the laptop over SSH.
2. In the new instance: `git clone <bundle> ~/platforrm-db-ob-release_v1` → `git checkout linux-k3s` → `git switch -c wsl-k3s`.
3. Frontend/backend/script fixes found on WSL are committed on `wsl-k3s`, brought back to the VM repo (bundle) and merged into `linux-k3s`, which stays the source of truth.
4. Backups: a second mirror on the Mac, `~/RunShore-Safe-Backups/runshore-wsl.git`, plus dated bundles.

(Alternative: push `linux-k3s` to the GitHub origin and clone from there – a separate decision.)

## 5. Plan (each step = one script run on the Mac; y before anything changes)

| Step | Script (to be written) | What it does |
|---|---|---|
| W0 | `runshore_wsl_k3s_audit.sh` | **Read-only.** Windows build, WSL version, instances, RAM/disk, `.wslconfig`, ports, Docker Desktop, what runs in the old instance (minikube, Docker, old RunShore) |
| W1 | `runshore_wsl_k3s_remove_old.sh` | After y: stop the old RunShore; `minikube delete`; uninstall minikube and Docker with the repo's uninstaller; archive and remove the old release folder; stop the old instances; prove nothing is left (`which`, `systemctl`, ports) |
| W2 | `runshore_wsl_k3s_new_vm.sh` | Create `RunShore-Ubuntu-24.04` (official image, SHA256, `wsl --import`, systemd, default user, password typed by you) |
| W3 | `runshore_wsl_k3s_clone.sh` | Bundle → laptop → clone → branch `wsl-k3s`; env files by name; HEAD matches the VM |
| W4 | (interactive) `bash setup/setup.sh` in the new instance | The setup program installs prerequisites (kubectl, k3s, Helm …), starts on the Kubernetes scope |
| W5 | `runshore_wsl_k3s_stack.sh` | Start RunShore detached; check Windows `localhost:5173/9999/8080` reach the instance |
| W6 | from the UI on Windows | Platform Deploy (k3s) → PMM → PostgreSQL → Register → Failover → Replication → Assessment → Workload → Insights |
| W7 | change scripts as needed | Any frontend/backend/script fix for WSL: backup → test → restore on failure → y → commit on `wsl-k3s` |
| W8 | `runshore_wsl_k3s_record.sh` | Evidence record `docs/linux-local/records/Linux-Record-StageW-WSL2-<date>.md`, commit, bundle back to the Mac, merge into `linux-k3s` |

## 6. Done when

- minikube and Docker are gone from the laptop (audit proves it).
- k3s in `RunShore-Ubuntu-24.04` passes `platform/local/k3s/validate.sh` (K3S VALIDATION: PASS).
- The UI's install indicator shows **Windows WSL2 · wsl-k3s** (and the Mac and the Linux VM show their own).
- PMM and PostgreSQL pass the same table as the VM record, from the Windows browser.
- The evidence record is committed on `wsl-k3s`, backed up on the Mac and merged into `linux-k3s`.
