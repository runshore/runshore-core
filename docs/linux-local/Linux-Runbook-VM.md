# Runbook – RunShore in the Linux VM (Lima + k3s)

*docs/linux-local/Linux-Runbook-VM.md · 2026-11-18*

## 1. The layout in one picture

```
Mac (browser)  localhost:5173 / 9999 / 8080
      │  held on the Mac by limactl (Lima port forward)
      ▼
Lima VM "runshore-linux"  (Ubuntu 24.04, 4 vCPU, 12 GiB, 80 GiB)
      ├─ RunShore: Vite UI :5173 · Node proxy :9999 · Go backend :8080
      │    repo ~/platforrm-db-ob-release_v1  (branch linux-k3s)
      └─ k3s (containerd)  context "k3s"
           namespaces: kube-system · pmm · cnpg-system · postgres
```

The browser always uses `http://localhost:5173`. "localhost" is the Mac, and Lima passes the three ports through to the VM. The VM's own IP (192.168.5.15) is internal to Lima and is not used.

## 2. Everyday commands (run on the Mac)

| Task | Command |
|---|---|
| Is the VM up? | `limactl list runshore-linux` |
| Start the VM | `limactl start runshore-linux` (k3s starts with it) |
| Shell into the VM | `limactl shell runshore-linux` |
| Start / restart RunShore (detached, checks ports) | `bash "$(ls -t ~/Downloads/runshore_use_vm_stack.sh \| head -1)"` |
| RunShore status | `limactl shell runshore-linux bash -lc 'cd ~/platforrm-db-ob-release_v1 && bash scripts/runtime/manage-stack.sh status'` |
| Cluster pods | `limactl shell runshore-linux kubectl --context k3s get pods -A` |
| Read-only status report | `bash "$(ls -t ~/Downloads/runshore_vm_status.sh \| head -1)"` |
| Back up the VM repo | `bash "$(ls -t ~/Downloads/runshore_vm_backup.sh \| head -1)"` |
| Stop the VM | `limactl stop runshore-linux` |

## 3. Rules learned the hard way

1. **Do not run `manage-stack.sh` in the Mac repo while the VM is up.** On the Mac, 5173/9999/8080 belong to Lima. The Mac script's `stop`/`reset` force-kills whatever owns those ports, which killed Lima's helper and stopped the VM (twice on 2026-11-18). Run `manage-stack.sh` only inside the VM.
2. **Start RunShore detached.** A `limactl shell … bash -lc '… manage-stack.sh reset'` run ends with the shell session, and the proxy and UI die with it (only the Go backend survived). Use `setsid nohup … &` – `runshore_use_vm_stack.sh` does this.
3. **Paste script output into the chat, not into Terminal.** Pasted into Terminal, every line is run as a command.
4. The "Reset Stack" button runs `manage-stack.sh reset` inside the VM; that is fine.

## 4. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Browser: "localhost refused to connect" | RunShore not running in the VM, or the VM is stopped | `limactl list`; then `runshore_use_vm_stack.sh` |
| UI shows Sybase/Docker again | The Mac copy of RunShore is answering on 5173/9999 | Stop the Mac copy (only when ports are NOT held by limactl), then `runshore_use_vm_stack.sh` |
| Button pressed, Activity says "running", nothing happens, no execution log | The request went to the wrong proxy (Mac copy) – see above | As above |
| "Clean start incomplete: replication teardown failed" | Teardowns failed when a namespace did not exist | Fixed in `8a20408` |
| Registration shows TRUE / DEPLOYED before the job ends | Panel polls the live state every 5 s | Fixed in `433c2fc` (shows REGISTERING… etc. while running) |
| Empty scope row, no pods, tab keeps spinning, VM healthy | Open issue (2026-11-18). Suspected: Chrome holding dead connections to `localhost:9999` after a restart | Check `http://localhost:9999/api/scope` in a new tab; `chrome://net-internals/#sockets` → Flush socket pools; quit Chrome (Cmd+Q); if it persists capture DevTools → Network (filter 9999, All) |
| Diagnostics seems to hang | Server returns in ~2 s but ~730 KB of text is slow to render | Later item; the full output is saved in `runtime/evidence/diagnostics/kubernetes/` |
| Insights shows nothing in the UI | The report is produced (see `runtime/evidence/insights/kubernetes/`) but not displayed | Later item |
| Proxy log: "context was not found … eks/aks" | The proxy polls every scope; the VM has no cloud contexts | Harmless noise (later item) |
| `/api/inventory` error "docker not found" | That route defaults to Docker | Not used by the UI (later item) |
| CNPG warning "barmanObjectStore deprecated, removed in 1.32" | Native Barman Cloud support is being retired | Future migration to the Barman Cloud Plugin (later item) |

## 5. Where things are written

| What | Where (inside the VM repo) |
|---|---|
| Every UI action's audit log | `runtime/executions/<timestamp>_<command>.log` |
| Backend / proxy / UI logs | `logs/go-core.log`, `logs/proxy-daemon.log`, `logs/frontend-ui.log` |
| Detached start log | `logs/stack-start.log` |
| PITR / assessment evidence | `db-platform/postgres/runtime/evidence/kubernetes/` |
| Failover / replication evidence | `runtime/failover/…`, `runtime/replication/…` |
| Workload evidence | `runtime/evidence/workload/kubernetes/postgres/<run>/` |
| Insights / reports | `runtime/evidence/insights/kubernetes/`, `runtime/evidence/reports/kubernetes/postgres/` |
| Diagnostics | `runtime/evidence/diagnostics/kubernetes/` |
| Change backups | `~/runshore_backups/<change>_<timestamp>/` |
