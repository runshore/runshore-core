# Platform rebuild runbook

How to bring a RunShore installation back from a broken or empty state on one host. This is a procedure assembled from the install and stack-control scripts. The clean-host steps (install, setup, validate) were exercised on a new Ubuntu 24.04 VM; the steps that redeploy databases and tools afterwards are NOT RUN in that evidence beyond PostgreSQL.

Do not remove system container runtime data as a troubleshooting step. Credentials you entered live in `shared/secrets/runtime/` on the host; keep that folder when you rebuild, or you will have to enter them again.

## 1. Decide how deep the rebuild is

| Situation | Do |
|---|---|
| The app does not respond but the cluster is fine | Step 2 only (restart the application) |
| A binary or the UI code changed | Step 2 with a full rebuild |
| The host is missing tools or the cluster is unhealthy | Steps 3 and 4 |
| New host or empty host | Steps 3 to 6 |

## 2. Restart the application

From the RunShore folder, in the Linux session (the Lima VM on macOS, the host on Linux, the WSL distribution on Windows):

- `bash scripts/runtime/manage-stack.sh status` shows the application processes.
- `bash scripts/runtime/manage-stack.sh` starts the Go backend (port 8080), the Node proxy (9999) and the web front end (5173) without rebuilding. It force-cleans ports 8080 and 9999 first.
- `bash scripts/runtime/manage-stack.sh restart` restarts the application, through its systemd service when that is installed. Add `--build` after a Go change. Use this instead of `systemctl restart runshore-stack`, which cannot ask first.
- A restart or stop cuts off a running job, such as a deploy. The script and the **Restart App** button name the running jobs and ask first. `--yes` confirms in advance.
- `bash scripts/runtime/manage-stack.sh full` rebuilds the front end and the backend, then starts them.
- `bash scripts/runtime/manage-stack.sh stop` stops only the application processes, including a leftover embedding port-forward on 18080. `reset` is stop followed by a normal start.

This script never starts or stops the cluster. Infrastructure is managed separately.

## 3. Check the host

`bash scripts/install/check_prereqs.sh` lists missing tools. `bash scripts/install/linux_host.sh validate` is read-only and must end with `RESULT: PASS`. It checks the operating system, CPUs, memory, disk, systemd, the tools, the K3s node, the service, and the three application ports. A memory warning is allowed (8 GB or more is recommended).

## 4. Install or repair prerequisites

`bash scripts/install/install_prereqs_linux.sh` installs the default profile (Go, Node.js, K3s, kubectl, Helm, Terraform and the cloud CLIs). It needs a real terminal for sudo and stops when run through a pipe. Downloads are checked against published SHA-256 values before anything is installed. Log: `dbplat-install.log` in your home folder.

On Windows, `scripts/install/windows/prepare_windows_host.ps1` (elevated PowerShell) enables WSL 2 first. On macOS, `bash setup/setup.sh` creates the Lima VM.

## 5. Set up

`bash setup/setup.sh` is the guided first-time setup. It creates the settings files, builds and starts the platform, installs database clients and installs the boot service `runshore-stack.service`. Credential screens may be left empty; the features that need them (New Relic, Splunk, Ask AI, cloud accounts) then stay unavailable until you add them under ADMIN.

## 6. Redeploy what you need

Open the UI at port 5173. Deploy a database, then a monitoring tool, then register the database with the tool. Every database must be deployed with a monitoring tool; setup does not continue without one, and MySQL is always deployed with PMM. See `docs/deployment-guides/` and `docs/registration/README.md`.

To rebuild the Ask AI meaning index after documents change, see `docs/reference/ask-ai-and-learn.md`.

## 7. Check the result

Run `bash scripts/install/linux_host.sh validate` again, then use each database's validate action in the UI. Record what you ran and the result.
