# Effort summary

*What was done to get RunShore working on Linux, 17–18 November 2026.*

RunShore was moved from a macOS set-up (Docker Desktop + minikube) to a Linux set-up that needs neither Docker nor minikube: **Ubuntu 24.04 + k3s with its own containerd**. The work followed the agreed brief: Audit → Backup → Synchronise → Clean up → Build VM → Clone → Setup → Kubernetes → Databases → Assessments → Observability → Documentation.

## Timeline

| When | Step | Outcome |
|---|---|---|
| 17 Nov, evening | Laptop cluster checks; decision to target k3s on Linux/WSL2 with no Docker/minikube | Brief agreed; Linux first, Windows (WSL2) next |
| 18 Nov, early | **Audit** of the Mac repo, disk, tools, old copies (`runshore_stage0_audit.sh`) | Inventory; the Mac repo stays in place |
| 18 Nov | **Backup and synchronise**: git bundle of the Mac repo (tag v2.5.17) with its uncommitted work | Commit `105028a` on branch `linux-k3s` |
| 18 Nov | **Build VM**: Lima `runshore-linux`, Ubuntu 24.04.5, 4 vCPU, 12 GiB, 80 GiB, no host mounts (`runshore_linux_vm_build.sh`) | Clean Linux machine; repo cloned from the bundle |
| 18 Nov | **k3s installer** in the repo's own installer; upstream kubectl instead of the k3s symlink | `540fefe`, `73656cf`; k3s v1.37.2, context `k3s` |
| 18 Nov | **Synchronise extras**: tools/, knowledge/, docs/reference/knowledge/ tracked; default scope kubernetes | `2f0707f`, `8aba8ce` |
| 18 Nov | **Setup program** hides Docker (code kept) | `89e77a7` |
| 18 Nov | **Stage A** – local Kubernetes on Linux = k3s in scopes.json, resolve_scope, preflight, proxy, Go backend, `platform/local/k3s/*` | `2639c5e`; K3S VALIDATION: PASS |
| 18 Nov | **Stage B** – images go straight into k3s containerd (`platform/lib/local_cluster.sh`) | `dffc33c` |
| 18 Nov, 08:25–11:30 | **Stage C** – PMM and PostgreSQL proven end to end from the UI | See the Stage C record |
| 18 Nov | Fixes found on the way: idempotent clean start; in-progress labels | `8a20408`, `433c2fc` |
| 18 Nov | **Documentation** (this set) and the Windows (WSL2) plan | `docs/linux-local/` |

## How the work was done

- **One script per task**, run on the Mac from `~/Downloads`, changing the VM through `limactl shell`. Every script shows each command, logs to the repo's `logs/` folder and copies its output to the clipboard.
- **Every change**: files checked unchanged → backed up in the VM → exact-text edits → tests (bash -n, Go vet/test, Node checks, a full UI build, real runs on k3s) → **automatic restore on failure** → diff shown → commit only after **y**.
- **Every commit backed up** off the VM: a mirror and a dated, verified git bundle on the Mac.
- **Secrets** handled by name only; nothing secret printed or committed.

## Figures

| Measure | Value |
|---|---|
| Commits on `linux-k3s` | 11 (from `105028a` to `433c2fc`) |
| Scripts written for the rebuild | about 20 (catalogue in this document) |
| UI actions proven on k3s | 11 (platform deploy, PMM, PostgreSQL deploy, registration, failover, replication, recover, PITR assessment, workload, Insights, Diagnostics) |
| Docker / minikube needed on Linux | none |

## Problems met and how they were solved

| Problem | Cause | Solution |
|---|---|---|
| k3s step failed during setup | `kubectl` was the k3s symlink, which reads a different kubeconfig | Install k3s with `INSTALL_K3S_SYMLINK=skip` and use upstream kubectl |
| UI said "out of date"; scope was Docker | git-ignored tools/ and knowledge/ were not copied; default scope docker | Sync extras, track them in git, default scope kubernetes |
| Preflight checked Docker on k3s | Docker check ran for every local context | Docker checked only for `minikube*` contexts |
| PMM deploy never started from the browser | The browser was talking to a Mac copy of RunShore on the same ports | Mac copy stopped; RunShore started in the VM; the Lima forward now owns the ports |
| VM stopped twice | `manage-stack.sh stop/reset` run in the Mac repo force-killed Lima's port-forward process | Rule: run manage-stack only inside the VM; guard planned |
| Proxy and UI died after start | Started from a one-off `limactl shell` command, killed when it ended | Start detached (`setsid nohup`) – `runshore_use_vm_stack.sh` |
| Reset Stack: "Clean start incomplete" | Teardowns failed when a namespace did not exist | `8a20408` – nothing to do now means OK |
| Registration TRUE before the job finished | Panel shows the live state polled every 5 s | `433c2fc` – REGISTERING… etc. while the job runs |
| Empty scope row / no pods / spinning tab | Open – Chrome's connections to `localhost:9999` after restarts suspected | Being diagnosed (DevTools Network capture) |
