# Linux and Windows install, clean-machine tests and release v2.6.1, 24 November 2026

What changed on 24 November: RunShore went from "runs on our three machines" to "installs on a
client's own Linux or Windows machine, is tested from a clean start, and ships as release v2.6.1".
For each item: symptom or goal, cause, what the platform does now, files. In the order it happened.

Earlier: `docs/history/2026-W47-environments-and-repo-sync.md` (20-23 Nov: the three environments,
repo sync, cloud ownership guard, AWS key rotation).
Detail:
- Client install guide: `docs/CLIENT_SETUP.md` (section 1: Linux machine, Windows PC)
- Windows: `docs/windows-wsl/Windows-WSL2-Runbook.md`
- Repo sync: `docs/repo-sync/README.md`
- Problems and fixes: `docs/troubleshooting.md`

## At a glance

| Result | Evidence |
|---|---|
| A client can install RunShore on any Ubuntu 24.04 / 22.04 or Debian 12 machine with three commands | `scripts/install/linux_host.sh deploy / validate / destroy` |
| RunShore starts by itself after a reboot, on Linux and on Windows | systemd unit `runshore-stack.service`; Windows logon task |
| A Windows PC is prepared by one script, including the BIOS virtualisation check | `scripts/install/windows/prepare_windows_host.ps1` |
| Clean Ubuntu 24.04 VM: install, reboot, uninstall | `tools/environments/runshore-linux-host-test.sh`: RESULT PASS, 10 minutes |
| Windows laptop wiped and reinstalled with only the client steps | `linux_host.sh validate`: PASS (1 warning: memory) |
| Existing Linux VM and Windows laptop pass the same check | `linux_host.sh validate`: PASS on both |
| Windows backend tests no longer stall | `TestEnsurePMMWebAccessStartsTunnel` 136 s FAIL -> 0.02 s PASS |
| Linux and Windows rebuild their Go backend on sync | repo-sync summary: `Linux backend : OK`, `Windows backend : OK` |
| First release with Linux and Windows support | `v2.6.1`, `~/platform-releases/v2.6.1/database-assessment-platform-v2.6.1.tar.gz` |

| Commit | Change |
|---|---|
| `5cc2f1f` | `manage-stack.sh`: stop and status never touch the Lima VM's port forwarding |
| `3fddada` | UI calls the proxy and backend on the host it was opened from (`services/hosts.js`) |
| `851c22e` | Backend: `kubectl config current-context` limited to 5 s; PMM tests independent of the machine |
| `2728323` | `runshore-wsl-memory.sh`, `runshore-win-reboot-diag.sh`; runbook: reboot PASS, memory decision |
| `3fbb250` | Logon task opens RunShore in Chrome; `scripts/install/runshore_service_linux.sh` |
| `2de4774` | `scripts/install/linux_host.sh`; `setup/setup.sh` offers the start-at-boot service |
| `966cf6a` | `tools/environments/runshore-linux-host-test.sh` (clean-machine test) |
| `2705fb9` | `prepare_windows_host.ps1`; uninstaller also purges `ansible-core`; stricter test |
| `5c91248` | Test counts only tools the installer added; Lima 1.x template syntax first |
| `b960d02` | Ansible no longer installed; `CLIENT_SETUP.md` covers Linux and Windows; troubleshooting rows |
| `de8428b` | `release.sh`: the hand-written "Unreleased" notes become the release notes |
| `9eb150f` | Release v2.6.0 (tagged; package stopped by the credential scan) |
| `5672162` | Test files build their fake keys at run time, so the release scan passes |
| `862491b` | Release v2.6.1 (package built) |

## The three environments (unchanged)

| Environment | Where | Repo | Branch |
|---|---|---|---|
| Mac (master: changes start here) | the Mac | `~/platform-db-macos-rel_v1` | `macos` |
| Linux | Lima VM `runshore-linux` on the Mac (Ubuntu 24.04, 4 CPU, 12 GiB) | `/home/<mac-user>.linux/platform-db-linux-rel_v1` | `linux-k3s` |
| Windows | laptop `runshore-laptop`, WSL 2 distro `RunShore-Ubuntu-24.04` (Windows 10 Home, 8 GB) | `/home/<win-user>/platform-db-win-rel_v1` | `wsl-k3s` |

Changes are made on the Mac and reach the others with `tools/repo-sync.sh`. One environment runs
clouds at a time (cloud ownership guard).

## 1. UI and the Lima VM (morning)

**HOST: ? and frozen scope buttons.** The UI called a hard-coded `localhost:9999` and `localhost:8080`.
Chrome tried IPv6 (`::1`, which Lima does not forward) or reused connections to a copy that had
stopped. Now `ui/frontend/src/services/hosts.js` derives both addresses from the host the page was
opened from; 34 call sites in 21 files use it. Open RunShore at `http://127.0.0.1:5173/`.

**Stopping the Mac stack took the Linux VM down.** `manage-stack.sh stop` killed whatever listened on
5173 / 9999 / 8080, including Lima's port forwarder. Now it acts on listeners only, skips Lima's
processes, refuses to start while Lima holds the ports, and `status` reports `LINUX VM (Lima)`.

## 2. Backend: a slow kubectl no longer stalls anything

**Symptom.** On Windows the backend rebuild failed: `TestEnsurePMMWebAccessStartsTunnel` took 136 s.
**Cause.** `kubectl config current-context` sometimes took about 28 s on WSL 2 under memory pressure
(5 GB for k3s plus a Go build; `/proc/pressure/memory` showed about 60 s of stalls since boot). The
PMM tests also called the real `kubectl`.
**Now.**
- `currentKubectlContext()` (`ui/backend/routes/connectioninfo.go`) stops after 5 s with
  "took longer than 5s (machine busy?)". It uses `exec.CommandContext` plus `cmd.WaitDelay`, because a
  child process holding the output pipe otherwise keeps it waiting.
- The PMM tests run with a PATH that holds only `bash`.
- New `routes/kubectl_timeout_test.go`: a hanging kubectl is cut off; a normal one still works.

**Result.** Mac: the PMM test 0.02 s. Windows: the full `routes` suite 1.6 s with nothing skipped.

## 3. The automatic backend rebuild in repo-sync, first real use

`tools/repo-sync.sh` rebuilds the Go backend on Linux and Windows when a merge changes it:
`go vet`, `go test`, back up the binary, build, swap, restart `runshore-stack.service`, wait for
HTTP 200. The kubectl fix was its first real run; both environments reported `backend : OK`.
It ran again for the test-file change in section 13. No manual rebuilds are needed any more.

## 4. WSL memory: what an 8 GB laptop allows

`tools/environments/runshore-wsl-memory.sh` (run from the Mac) reads Windows RAM, `.wslconfig`, WSL's
`free -m` and memory stalls, and offers a limit of RAM minus 4 GB (at most 12 GB), only if that is more
than WSL has. Result on the laptop: 8 GB RAM, so WSL stays at 5 GB. Windows keeps about 3 GB and had
1.4 GB free. Decision: keep 5 GB; the kubectl limit absorbs the short stalls; 12 GB needs a 16 GB machine.
`free` (191 MB) was a red herring: `available` (3.3 GB) is what counts.

## 5. Windows after a reboot

**Test.** Laptop restarted remotely (`ssh runshore-laptop "shutdown /r /t 0"`).
`tools/environments/runshore-win-reboot-diag.sh` (read-only, from the Mac) then showed:
- Before anyone logged in: the logon task had never run (result 267011). WSL starts only at logon.
- After login: the task ran (result 0); `runshore-stack.service` active, k3s active, UI HTTP 200.

**Then: open the app too.** The logon task now runs `%LOCALAPPDATA%\RunShore\runshore-logon.ps1`.
It starts WSL, waits up to 5 minutes for `http://127.0.0.1:5173/`, then opens it in Chrome (or the
default browser), with a log next to it. It is applied with
`RUNSHORE_ONLY=windows bash tools/environments/runshore-stack-autostart.sh`, which skips the Linux step,
runs the task once as a test, and does not restart WSL when it already works. Verified: Chrome opened.

## 6. Any Linux machine: install, check, remove

Goal: a company runs RunShore on its own VM (VMware, Hyper-V, VirtualBox, cloud) without a Mac.
RunShore needs a Linux machine with systemd. Nothing has to be enabled inside the VM: k3s runs plain
containers, with no nested virtualisation.

| Piece | What it does |
|---|---|
| `scripts/install/runshore_service_linux.sh install / status / remove` | Writes and enables `runshore-stack.service` (starts `manage-stack.sh start` after k3s at boot). Runs as root via sudo; the app runs as the user. Idempotent: an identical unit is left alone, a running service is not restarted. `remove` keeps a copy in `logs/backups/`. `--no-start` installs only. |
| `setup/setup.sh` (end) | On Linux, offers the service: "Add the service? (Type y and Enter...)". Says so if it is already enabled. Never changes setup's exit code. |
| `scripts/install/linux_host.sh deploy` | Runs `setup/setup.sh`: installs missing tools (`install_prereqs_linux.sh`), starts RunShore, runs the setup screens, offers the service. |
| `scripts/install/linux_host.sh validate` | Read-only, 13 checks: OS, CPUs, memory, disk, systemd, tools, k3s service, node Ready, start at boot, service, UI :5173, proxy `:9999/health`, backend `:8080/health`. Ends `RESULT: PASS` or `FAIL`. |
| `scripts/install/linux_host.sh destroy` | Asks y (or `--yes`): removes the service, stops RunShore, runs `uninstall_prereqs_linux.sh --yes` (only tools the installer recorded, including k3s and its local data). Keeps the folder and settings and prints the `rm -rf` to remove them. |

The first `npm ci` and Go build can take longer than the service's 300 s start limit, so RunShore is
started by hand first (as setup does) and then moved under systemd.

## 7. Real checks on the existing hosts

- `runshore_service_linux.sh status` then `install` on Linux and Windows: "identical -> no change" and
  "already active -> not restarted" on both. The new script writes exactly the unit they already ran.
- `linux_host.sh validate`: Linux VM PASS (0 warnings); Windows PASS (1 warning: 5 GB memory).

## 8. Windows WSL wiped and reinstalled with the client steps

Scope chosen: RunShore only (the WSL distro, GitHub deploy key, `.wslconfig` and logon task stay).
1. Safety check and settings backup (from the Mac, read and copy only): no work missing from GitHub;
   which tools `destroy` removes; settings and the client-app files (`.env`, `wp-config.php`) copied to
   `~/runshore-backup-<time>/` (mode 700, names only in the output).
2. `linux_host.sh destroy`: service removed, RunShore stopped, 14 tools removed, 0 failed.
   Ansible stayed: installed before the installer kept its record.
3. Folder deleted; fresh `git clone -b wsl-k3s`.
4. `linux_host.sh deploy`: 14 tools installed, 0 failed; k3s cluster ready; RunShore built and started;
   setup screens (settings entered fresh: `secrets.env` created during setup); service added.
5. `linux_host.sh validate`: PASS. About 37 minutes from deploy to PASS.
6. repo-sync with the freshly cloned repo: OK.

## 9. Clean-machine test: a throwaway Ubuntu VM

`tools/environments/runshore-linux-host-test.sh` (a developer tool, run from the Mac; clients never run
it) stands in for "a company's fresh VM":
1. Creates Lima VM `runshore-test` (Ubuntu 24.04, 4 CPU, 8 GiB, 40 GiB) with no shared folders and no
   port forwarding, so it is clean and does not clash with `runshore-linux` or the Mac stack.
2. Copies the committed code in (`git archive`, like a release).
3. Installs the tools, starts RunShore, adds the service, validates.
4. Reboots the VM; the UI must come back with nobody starting it; validates again.
5. `destroy --yes`; checks the service is gone, the UI is down and no tool the installer added is left.
6. Deletes the VM.

What the runs found and fixed:
- Run 1: PASS, but `✗ Ansible still present`. Ubuntu 24.04 puts `/usr/bin/ansible` in `ansible-core`;
  the uninstaller only purged `ansible`. Reproduced on Ubuntu 24.04, fixed, verified. The test's
  "clean" check had missed it, so it now checks every installed tool and the destroy exit code.
- Run 2: `jq` reported as left behind. It was on the clean image before the install, so `destroy`
  rightly kept it. The test now records the tools present before installing and checks only the others.
- Lima 1.1.1 only knows `template://ubuntu-24.04` (Lima 2.x: `template:ubuntu-24.04`); the old syntax
  is tried first.
- Run 3: every step OK or PASS; install 15 tools, 0 failed; uninstall 15 removed, 0 failed;
  `RESULT: PASS -- clean Ubuntu install, reboot and uninstall all work`, 10 minutes.

## 10. Windows PC preparation, including BIOS virtualisation

On Windows, WSL 2 needs CPU virtualisation in the firmware, which no script can switch on.
`scripts/install/windows/prepare_windows_host.ps1` (PowerShell as administrator; Windows PowerShell 5.1,
plain ASCII) checks and prepares everything else, step by step, and can be run again after each restart:
1. Windows version: build 19041 or newer (Windows 10 Home and Pro both work).
2. Virtualisation: on if a hypervisor already runs or the CPU reports it enabled in firmware. If off,
   it stops with instructions: firmware key per maker (Dell, HP, Lenovo, ASUS, Acer, MSI, Surface), the
   setting name (Intel VT-x, AMD SVM / AMD-V), and "ask IT" for locked company laptops.
3. Windows features: Windows Subsystem for Linux, Virtual Machine Platform; then "restart and run again".
4. WSL: updated, version 2 by default.
5. Ubuntu 24.04 as `RunShore-Ubuntu-24.04`; the user creates the Linux account once; systemd on.
6. `.wslconfig`: memory = RAM minus 4 GB (at most 12 GB) unless the user set their own; no idle shutdown.
7. Logon task: start WSL, wait for RunShore, open Chrome.

`-CheckOnly` reports without changes and without administrator rights. Exit codes: 0 ready,
1 blocked, 3 restart or next step needed. Tested with PowerShell 7 against a simulated Windows
(current laptop, virtualisation off, features off, not administrator), then for real on the laptop with
`-CheckOnly`: all 7 steps PASS, exit 0 (Windows 10 Home build 19045, i7-4500U, 8 GB).

## 11. Ansible is no longer installed

Nothing that runs uses Ansible. The only callers are the old VM-era Sybase scripts in
`db-platform/sybase/legacy/ansible/` and validation scripts that nothing calls; the repo has no
inventory or playbooks for them. Removed from `install_prereqs_linux.sh`, `install_prereqs_macos.sh`
and `check_prereqs.sh` (which wrongly said "needed for Sybase"). The uninstaller still removes it,
including `ansible-core`, from machines where an older installer added it. Verified on Ubuntu 24.04:
the scripts group installs python3 and jq only.

## 12. Client guide: Linux and Windows are supported

`docs/CLIENT_SETUP.md` section 1 now lists the supported machines (Linux, Windows 10/11 Home or Pro,
Mac) and has two step-by-step parts:
- **Linux machine:** get the release (`sha256sum -c`, `tar -xzf`), `deploy`, `validate`, open
  `http://127.0.0.1:5173/`, after a reboot, `destroy`. A VM without a desktop is used through an SSH
  tunnel, and all three ports are needed because the UI calls the proxy and backend on the same address:
  `ssh -L 5173:127.0.0.1:5173 -L 9999:127.0.0.1:9999 -L 8080:127.0.0.1:8080 you@vm-address`.
- **Windows PC:** unpack the release on Windows, run `prepare_windows_host.ps1` as administrator,
  unpack the release inside Ubuntu (much faster than under `/mnt/c`), then the Linux steps.

Sections 2, 3 and 7 note that on Linux and Windows `deploy` starts the platform and `validate` checks it.
Seven troubleshooting rows were added (see "Problems met" below).

## 13. Releases v2.6.0 and v2.6.1

**Release notes.** `scripts/release/release.sh` built notes from commit messages; 17 of them were
`repo-sync: Mac working tree at ...`. Now those are left out (and counted), and a `## Unreleased`
section in `docs/CHANGELOG.md` becomes the new version's section with its hand-written notes kept and
the real commits listed under it. Without such a section it behaves as before.
A single Mac script (one-off, in Downloads) runs the whole release: checks (branch `macos`, clean,
same as GitHub), `release.sh <patch|minor|major>`, `git push --follow-tags`, `package_release.sh`.

**v2.6.0.** Tagged and pushed with the full 21-24 Nov notes. The push also sent four old local tags
(v2.2.18-v2.2.21) to GitHub, which is harmless. The package was not built: the credential scan found
key-shaped text in three test files (`platform/lib/workload_assessment_test.sh`,
`ui/backend/ai/knowledge_test.go`, `ui/backend/routes/admin_pair_rotation_test.go`). All were made-up
values (checked by shape only, no values shown); none is a real credential. The scan stays as strict.
The tests now join their fake keys at run time (`"AKIA" + "..."`, `"github_pat_" + "..."`,
`"sk-ant-""..."`), so the source holds nothing key-shaped while the tests see the same values.
Mac: `go vet` and `go test` for `routes` and `ai` pass, and the workload test 19/19. Linux and Windows
rebuilt their backend on sync: OK.

**v2.6.1.** Credential scan clean; personal email not in any file; setup's vet, tests and build pass
from the packaged copy. File:
`~/platform-releases/v2.6.1/database-assessment-platform-v2.6.1.tar.gz` (6,619 files) plus `.sha256`.
A published tag is not moved, so the fix became a patch release. All three repos are on `862491b`.

## Supported machines (as of v2.6.1)

| Machine | Status | Needs |
|---|---|---|
| Linux: Ubuntu 24.04 / 22.04, Debian 12, with systemd (VMware, Hyper-V, VirtualBox, cloud VM, PC) | Supported, tested from clean | 4 CPUs, 8 GB (12+ for the full platform), 20 GB disk, sudo, internet |
| Windows 10 (19041+) / 11, Home or Pro, through WSL 2 | Supported, tested by reinstall | CPU virtualisation on in the BIOS |
| Mac, macOS 13+ | Supported | Apple silicon recommended |
| Docker / Kubernetes packaging (RunShore itself as containers) | Planned | Images for proxy, UI and backend; Helm chart |

## Quick reference

All on the Linux machine (or in Ubuntu on Windows), from the RunShore folder:

    bash scripts/install/linux_host.sh deploy       # install (asks y for tools; setup screens; service)
    bash scripts/install/linux_host.sh validate     # read-only check, must end RESULT: PASS
    bash scripts/install/runshore_service_linux.sh status
    bash scripts/install/linux_host.sh destroy      # asks y; keeps the folder and settings

Windows, PowerShell as administrator, in the unpacked release:

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\install\windows\prepare_windows_host.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\install\windows\prepare_windows_host.ps1 -CheckOnly

From the Mac (developer tools):

    bash tools/repo-sync.sh                                        # Mac -> GitHub -> Linux and Windows
    bash tools/environments/runshore-linux-host-test.sh            # clean-VM install/reboot/uninstall test
    bash tools/environments/runshore-wsl-memory.sh                 # WSL memory check / change
    bash tools/environments/runshore-win-reboot-diag.sh            # Windows after a reboot (read-only)
    RUNSHORE_ONLY=windows bash tools/environments/runshore-stack-autostart.sh   # Windows logon task only

Releasing (Mac, after a sync): `scripts/release/release.sh patch|minor|major`, then
`git push --follow-tags origin macos`, then `scripts/release/package_release.sh`.

## Problems met (all in `docs/troubleshooting.md`)

| Symptom | Cause | Fix |
|---|---|---|
| Windows rebuild: PMM test 136 s, FAIL | slow `kubectl` under memory pressure; tests called the real kubectl | 5 s limit; tests use a bash-only PATH |
| `destroy`: `✗ Ansible still present` | `/usr/bin/ansible` is in `ansible-core` | uninstaller purges both; Ansible no longer installed |
| `prepare_windows_host.ps1`: virtualisation OFF | firmware setting | follow the printed BIOS steps; company laptop: ask IT |
| `prepare_windows_host.ps1` exit 3 | feature just enabled, or no Linux user yet | restart (or create the user), run it again |
| `ssh ... wsl.exe --cd ~` opens in `/` | the Mac expanded `~` | quote the whole remote command |
| Tunnelled UI shows `HOST: ?` | only port 5173 tunnelled | tunnel 5173, 9999 and 8080 |
| `package_release.sh` cannot open `build_knowledge_bundle.py` | it packages the newest tag, which predates the packager | make a new release tag first |
| Release scan flags test files | fake keys shaped like real ones | build the fake key at run time; keep the scan strict |
| Lima: `template ".yaml" not found` | Lima 1.x syntax | `template://ubuntu-24.04` (tried first) |
| Laptop UI not up after reboot | nobody logged in; the logon task runs at logon | log in; it then starts and opens Chrome |

## Ways of working kept

- Changes start on the Mac and reach Linux and Windows through `tools/repo-sync.sh`; the backend is
  rebuilt there automatically when it changes.
- Every changed file is backed up first (`logs/backups/<change>-<date>/`) and restored if a check fails.
- Scripts are idempotent, show each command, say where they run, and ask
  "(Type y and Enter. Do not paste other commands while this waits.)" before changing anything.
- Secrets are never printed or committed: names only. Values are checked by shape when needed.
- Tested before delivery: sandbox tests (fake systemd, fake Windows, PowerShell 7, a real Ubuntu 24.04
  package install), then real read-only checks on the hosts, then the real run.

## Open items after 24 Nov

| Item | Note |
|---|---|
| 17 Word/PDF documents in the release (including an interview guide and the Linux rebuild report) | decide whether client packages should leave them out (would be v2.6.2) |
| v2.6.1 changelog entry says only "repo-sync commits" | add one line describing the fake-key fix |
| Ownership guard phase 2 | UI owner chip per cloud, Take ownership button, guard failover / workload / restore |
| Full Windows UI validation | screens, about 25 console warnings, other databases |
| Containerise RunShore | images for proxy, UI and backend; Helm chart; ties into customer-Kubernetes integration |
| RHEL and other Linux families | installer supports Ubuntu and Debian only |
| Windows without login | RunShore on WSL starts at logon; a start-at-boot task without login is untested on Windows 10 |
| `wp-config.php` for fresh clones | per-environment file, not in git |
| Azure / GCP ADMIN authentication | handover priority 5 |
| `troubleshooting.md` in the Ask AI release bundle | blocked by credential-shaped example lines (lines 440, 989, 992) |
