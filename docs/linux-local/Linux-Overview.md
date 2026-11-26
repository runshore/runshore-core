# RunShore on Linux (k3s) – Overview

*docs/linux-local/Linux-Overview.md · branch `linux-k3s` · 2026-11-18*

This folder documents how RunShore runs on **Linux with k3s** (containerd) instead of Docker and minikube, how it was built, what has been proven, and how to repeat it on **Windows under WSL2**. Ask AI reads these files: ask, for example, "how do I start RunShore in the Linux VM?" or "what is left for MySQL on k3s?".

| File | What it is |
|---|---|
| `Linux-Overview.md` | This overview |
| `Linux-Effort-Summary.md` | What was done, timeline, problems met and how they were solved |
| `Linux-Troubleshooting-Section.md` | The Linux rows added to `docs/troubleshooting.md` |
| `Linux-Rebuild-Report.docx` / `.pdf` | All of these documents as one downloadable report |
| `Linux-Handover-Prompt.md` | Self-contained prompt to continue the work in a new session |
| `Linux-Runbook-VM.md` | Day-to-day operation and troubleshooting of the Linux VM |
| `Linux-Scripts-Catalogue.md` | Every script used for the Linux rebuild, what it does and when to use it |
| `Linux-Windows-WSL2-Plan.md` | Requirements and step-by-step plan for the Windows laptop (WSL2) |
| `Linux-Open-Items.md` | What is left, in order, plus app improvements parked for later |
| `records/Linux-Record-StageC-PostgreSQL-PMM-k3s-20261118.md` | Evidence: PMM + PostgreSQL proven on k3s |
| `records/stage1_sync_vm_20261118_062913.md` | Evidence: sync of the Mac repo and VM build (earlier record) |

## Why k3s

Clients run Kubernetes, not minikube, and a Linux host should not need Docker to run a local cluster. k3s is a single-binary, CNCF-certified Kubernetes distribution with its own containerd, a local-path storage provisioner and metrics-server. On macOS, RunShore keeps using minikube; on Linux and WSL2 it uses k3s.

## How the code chooses k3s

| Piece | Linux behaviour |
|---|---|
| `shared/config/scopes.json` | kubernetes scope has `"kube_context_linux": "k3s"` |
| `shared/env/resolve_scope.sh` | on Linux (`DBPLAT_OS` or `uname -s`), `KUBE_CONTEXT` = `kube_context_linux` |
| `platform/lib/cluster_preflight.sh` | same Linux rule; checks Docker only when the context is `minikube*`; for k3s asks "is Kubernetes answering?" (`/readyz`, 10 s) |
| `ui/frontend/src/server/proxy.js` | uses `kube_context_linux` when `process.platform === "linux"` |
| `ui/backend/scope/manager.go` | `k3s` is a candidate local context |
| `ui/backend/routes/environment.go` | platform Deploy/Verify/Restart/Shutdown/Destroy run `platform/local/k3s/*` on Linux, `platform/local/minikube/*` elsewhere |
| `platform/local/k3s/` | `deploy.sh`, `validate.sh`, `verify.sh`, `restart.sh`, `shutdown.sh`, `verify_shutdown.sh`, `destroy.sh`, `common.sh` |
| `platform/lib/local_cluster.sh` | puts images into the local cluster: minikube = docker pull + image load; k3s = `sudo -n k3s crictl pull` (or the pod pulls) |
| `scripts/install/install_prereqs_linux.sh` | groups: required (Go, Node, Chrome), kubernetes (kubectl, k3s, k3s configure, Helm); Docker + minikube only with `--only docker` |

## What has been proven on k3s (2026-11-18)

| Action (from the UI) | Result |
|---|---|
| Platform Deploy (k3s) | PASS |
| PMM deploy | PASS – 3m13s (server, client, dashboards, token) |
| PostgreSQL deploy | PASS – 2m48s (CNPG 3 instances, MinIO, monitor role, 10/10 validation) |
| PMM registration (PostgreSQL) | PASS – 20s |
| Failover | PASS – 44s (primary -1 killed, -2 promoted, 3/3 back) |
| Replication | PASS – 12s (marker on replica in 1 s) |
| Recover | PASS – healthy, nothing to do |
| Assessment (PITR) | PASS – 1m20s (5001-5003 and 9999 found, 10000 excluded) |
| Workload (pgbench) | PASS – ~709 tps average, 6.1 ms, 0 errors |
| Insights | PASS – 17/17 metrics, PMM agrees with pgbench |
| Diagnostics | PASS on the server (~2 s); browser display of ~730 KB is slow (later item) |

Details and timings: `records/Linux-Record-StageC-PostgreSQL-PMM-k3s-20261118.md`.
