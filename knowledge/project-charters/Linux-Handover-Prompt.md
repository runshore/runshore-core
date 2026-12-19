# RunShore – Linux (k3s) Repository: Handover Prompt

*Paste this whole file into a new session to continue the Linux / Windows (WSL2) work. Last updated 2026-11-18.*

---

## 1. Who I am and what RunShore is

I am a senior DBA / platform engineer building **RunShore**, a database assessment platform: a React/Vite UI (port 5173), a Node proxy (`ui/frontend/src/server/proxy.js`, port 9999) and a Go backend (`ui/backend`, port 8080, binary `database-assessment-platform`). It deploys databases (PostgreSQL, MySQL, MongoDB, Sybase ASE) and observability tools (PMM, Splunk, New Relic) on local Kubernetes or the clouds (AWS/Azure/GCP), then runs assessments (backup → PITR → restore), failover, replication, workload and Insights tests and keeps evidence.

`shared/config/scopes.json` is the single source of truth for scopes; it is read by `shared/env/resolve_scope.sh` (bash/jq), `proxy.js` and the Go scope manager. `platform/lib/cluster_preflight.sh` wraps every `/kubernetes/` action. `scripts/runtime/manage-stack.sh` (start | reset | stop | status | full) runs the three application processes.

## 2. The goal

A **working Linux repository** of RunShore that runs on **k3s with its own containerd — no Docker Engine, no minikube** — first in an Ubuntu 24.04 VM on my Mac, then on my Windows laptop under **WSL2 Ubuntu 24.04**. The existing setup application stays the single installer and orchestrator. I must submit this week.

Brief order: Audit → Backup → Synchronise → Clean up → Build VM → Clone → Setup → Kubernetes → Databases → Assessments → Observability → Documentation.

## 3. Decisions already made (do not reopen without asking)

- **The Linux VM repo is the source of truth.** The Mac repo stays in place but is no longer where Linux work happens.
- **Local Kubernetes on Linux/WSL = k3s** (containerd). On macOS it stays minikube. `scopes.json` has `kube_context_linux: "k3s"`; resolve_scope, preflight, proxy and the Go scope manager pick it on Linux.
- **Docker is hidden, not deleted**: removed from the setup program (wizard and prereq check); Docker-scope code is kept. A fresh install starts on the **Kubernetes** scope.
- `tools/`, `knowledge/` and `docs/reference/knowledge/` are **tracked in git** in the Linux repo (they were git-ignored on the Mac). `tools/secure.sh` stays out.
- Ubuntu/Debian only for this submission (RHEL later).
- LOCAL (RunShore-managed k3s) before CLIENT (customer clusters via kubeconfig).
- **Windows laptop:** RunShore gets its **own new Ubuntu VM** (a fresh WSL2 instance, `RunShore-Ubuntu-24.04`), like the Mac's Lima VM. **minikube and Docker are removed from the laptop as part of the install.** The repo there is a separate clone on branch `wsl-k3s`; frontend/backend changes needed for Windows/WSL2 are made there and merged back into `linux-k3s`.
- Two client options long-term: (1) the client loads their DB into RunShore and runs the client app; (2) RunShore plugs into the client's Kubernetes via kubeconfig.
- Never claim a database works on k3s until it has been tested end to end.
- **Scope of the Linux branch:** only change what is broken on Linux. App improvements that also affect the Mac go on the "later" list (exception: the in-progress label change `433c2fc`, which I accepted).

## 4. Environment facts

| Item | Value |
|---|---|
| VM | Lima `runshore-linux`, Ubuntu 24.04.5, VZ driver, 4 vCPU, 12 GiB RAM, 80 GiB disk, `mounts: []`, Lima containerd disabled |
| Port forwards | 5173, 9999, 8080 → Mac `localhost` (held on the Mac by `limactl`) |
| Shell into VM | `limactl shell runshore-linux` (ssh host alias `lima-runshore-linux`) |
| VM repo | `~/platforrm-db-ob-release_v1`, branch **`linux-k3s`** |
| k3s | v1.37.2+k3s1, containerd 2.3.7-k3s1; installed with `INSTALL_K3S_SYMLINK=skip`, `--disable traefik`, `--write-kubeconfig-mode 0644`; upstream `kubectl`; context **`k3s`** merged into `~/.kube/config`; StorageClass `standard` → local-path |
| Backups | Mirror `~/RunShore-Safe-Backups/runshore-linux.git` + dated bundles in `~/RunShore-Safe-Backups/runshore-linux-bundles/` (keeps 10), via `~/Downloads/runshore_vm_backup.sh` |
| VM file backups | Every change script backs up changed files to `~/runshore_backups/<change>_<timestamp>/` inside the VM |
| Laptop | Windows 10 Home, ~8 GB RAM, SSH `<win-user>@192.0.2.10`; WSL distro `Ubuntu-24.04` (systemd on, `.wslconfig` memory 5 GB, swap 4 GB); also an old Ubuntu 18.04 distro; minikube on Docker inside WSL currently runs psmdb (MongoDB) scaled to 1 member – **to be removed** |

## 5. Commit history on `linux-k3s`

| Commit | What |
|---|---|
| `105028a` | Mac working tree brought in (33 changed, 57 untracked) |
| `540fefe`, `73656cf` | k3s installer (`install_prereqs_linux.sh`); upstream kubectl instead of the k3s symlink |
| `2d6cdfb` | Sync / VM records |
| `2f0707f` | tools/, knowledge/, docs/reference/knowledge/ tracked |
| `8aba8ce` | Default scope = kubernetes |
| `89e77a7` | Setup program hides Docker |
| `2639c5e` | **Stage A** – local Kubernetes on Linux/WSL = k3s (scopes.json, resolve_scope, preflight, proxy, Go scope manager, `platform/local/k3s/*`) |
| `dffc33c` | **Stage B** – `platform/lib/local_cluster.sh` (images into minikube or k3s containerd); PostgreSQL MinIO deploy uses it |
| `8a20408` | Idempotent clean start on k3s (teardowns/stops with nothing to do now pass) |
| `433c2fc` | UI shows DEPLOYING… / REGISTERING… while the job a panel started is running |

## 6. Status (2026-11-18)

**Proven on k3s in the VM, through the UI (evidence in `docs/linux-local/records/`):**
k3s platform deploy; PMM deploy (server + client, dashboards, token); PostgreSQL deploy (CNPG 3 instances + MinIO backup store, images pulled into k3s with crictl); PMM registration; failover; replication; recover; PITR assessment; pgbench workload; Insights report; Diagnostics (server side).

**Not yet done on Linux:** MySQL, MongoDB, Sybase on k3s; tests *under load* (workload running during failover/PITR); Splunk and New Relic on k3s; CLIENT kubeconfig scope; Windows WSL2 install.

## 7. Next steps, in order

0. **Install indicator in the UI** (requested 2026-11-18): a badge showing macOS / Linux VM / Windows WSL2 plus host, branch and commit, reported by the backend, identical code on all three installs.
1. Commit the documentation set (this file and its siblings) into `docs/linux-local/` – script `runshore_vm_docs_linux.sh`.
2. **Windows (WSL2) install** – see `Linux-Windows-WSL2-Plan.md`: read-only audit of the laptop → remove minikube, Docker and the old release → create the new instance `RunShore-Ubuntu-24.04` → clone the repo (bundle) on branch `wsl-k3s` → setup → k3s → PMM → PostgreSQL → same tests as the VM; frontend/backend fixes for WSL2 on `wsl-k3s`.
3. Re-run PostgreSQL Failover and Assessment **under load** (start the workload first) for "resilience under load" evidence.
4. **MySQL on k3s** – its MinIO image is built with Docker today; needs a Docker-free path (build with a containerd builder such as nerdctl + BuildKit, or use a published image) and must adopt `platform/lib/local_cluster.sh`.
5. MongoDB on k3s, then Sybase (Sybase builds its own image from the client-supplied SAP installer – same builder question).
6. Remaining items in `Linux-Open-Items.md`.

## 8. Working method (mandatory)

- Deliver each task as **one downloadable script** placed in `~/Downloads`, run as
  `bash "$(ls -t ~/Downloads/<name>.sh | head -1)"` in a fenced code block. Check the Downloads copy matches (md5) before telling me to run it.
- Scripts: `set -Eeuo pipefail`, show each command as it runs (`+ …`), log to the Mac repo `logs/`, copy output to the clipboard with `pbcopy`, ERR trap that only prints when `-e` is active.
- Change scripts (run on the Mac, change the VM through `limactl shell`): check the files are unchanged → back up → exact-text edits (each old text must appear exactly once) → tests in the VM (bash -n, go vet/test, node checks, `vite build`, real runs on k3s) → **restore on failure** → show the diff → prompt **"(Type y and Enter. Do not paste other commands while this waits.)"** → commit → offer `runshore_vm_backup.sh`.
- Consistency rule: a change applies to all databases (MySQL, PostgreSQL, MongoDB, Sybase) and all clouds together unless there is a specific exemption. Principles: consistency, idempotency, simplicity; every action starts from a clean environment.
- Never print or commit secret values (names only). Never touch `tools/secure.sh`. Never stop my own services (e.g. httpd on 8000).
- Plain, short answers with progress updates; show the commands being run and what they returned.

## 9. Hard-won rules for the Linux VM

- **Never run `manage-stack.sh` in the Mac repo while the VM is up.** On the Mac, ports 5173/9999/8080 belong to Lima's forwarder; the Mac `stop` force-kills whatever owns those ports and took the VM down twice on 2026-11-18.
- Start RunShore in the VM **detached**, or it dies when the `limactl shell` command ends:
  `limactl shell runshore-linux bash -lc 'cd ~/platforrm-db-ob-release_v1 && setsid nohup bash scripts/runtime/manage-stack.sh reset > logs/stack-start.log 2>&1 < /dev/null &'`
  (`~/Downloads/runshore_use_vm_stack.sh` does this and checks the ports.)
- **Open issue (2026-11-18, being diagnosed):** after the VM or stack restarted, Chrome showed the UI with an empty scope row and no pods, and one tab never stopped spinning, while the VM answered normally (`http://localhost:9999/api/scope` returned in milliseconds from another browser). Suspected cause: Chrome holding dead connections to `localhost:9999`. Flushing socket pools (`chrome://net-internals/#sockets`) made the direct URL work but did not fix the UI tab; next step is a DevTools Network capture (filter `9999`, "All") of a fresh `localhost:5173` load.
- Pasting script output back into Terminal runs every line as a command – paste it into the chat instead.
