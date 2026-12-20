
<!-- dbplat-linux-k3s-troubleshooting -->
## Linux (k3s) and the Linux VM

Full detail: `docs/linux-local/Linux-Runbook-VM.md`.

| Symptom | Cause | Fix |
|---|---|---|
| Browser "localhost refused to connect" (Linux VM) | RunShore not running in the VM, or the VM is stopped | `limactl list runshore-linux`; start RunShore detached (`runshore_use_vm_stack.sh`) |
| The VM stopped after running `manage-stack.sh` on the Mac | On the Mac, ports 5173/9999/8080 belong to Lima's port forward; the Mac `stop`/`reset` force-kills their owner | Run `manage-stack.sh` only inside the VM; `limactl start runshore-linux` |
| Proxy and UI die right after a start from `limactl shell … bash -lc` | They are killed when that shell session ends | Start detached: `setsid nohup bash scripts/runtime/manage-stack.sh reset > logs/stack-start.log 2>&1 < /dev/null &` |
| UI shows Sybase/Docker again; buttons run nothing | A Mac copy of RunShore answers on the same ports | Stop the Mac copy only if the ports are NOT held by `limactl`; start RunShore in the VM |
| k3s step fails during setup | `kubectl` is the k3s symlink (reads `/etc/rancher/k3s/k3s.yaml`) | Installer uses `INSTALL_K3S_SYMLINK=skip` and upstream kubectl; context `k3s` in `~/.kube/config` |
| Preflight asks for Docker on Linux | Old rule checked Docker for every local context | Docker is checked only for `minikube*` contexts |
| Reset Stack: "Clean start incomplete" | Teardowns failed when a namespace did not exist | Fixed in `8a20408` |
| Status reads DEPLOYED/REGISTERED before the job ends | The panel shows the live state polled every 5 s | Fixed in `433c2fc` (DEPLOYING…/REGISTERING… while running) |
| Empty scope row, no pods, tab keeps spinning, VM healthy | Open: Chrome's connections to `localhost:9999` after restarts suspected | Check `http://localhost:9999/api/scope`; flush `chrome://net-internals/#sockets` or quit Chrome |
| Not sure which copy of RunShore the browser is using | Mac copy and VM copy use the same ports | The **HOST** chip in the top bar shows MAC, LINUX VM or WINDOWS WSL2 and the git branch (after `runshore_vm_host_indicator.sh`) |
