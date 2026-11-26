# Environments and repository sync, 20–21 November 2026

What changed in how RunShore runs across its three environments, and how the repositories are kept in step: symptom, cause, what the platform does now, files. In the order it happened.

Earlier: `docs/history/2026-W45-platform-changes.md`.
Next: `docs/history/2026-W48-linux-windows-install-and-v2.6.1.md` (24 Nov: Linux and Windows install, clean-machine tests, release v2.6.1).
Detail:
- Windows: `docs/windows-wsl/Windows-WSL2-Runbook.md`
- Repo sync: `docs/repo-sync/README.md`

| Commit | Change |
|---|---|
| `738d138` | `repo-sync: Mac working tree`: Vite `host: '127.0.0.1'`, `tools/repo-sync.sh`, `docs/repo-sync/README.md` |
| `5067d86` | Stop tracking client-app credential files; repo-sync secrets guard |

All three branches (`macos`, `linux-k3s` and `wsl-k3s`) are at `5067d86` on GitHub after the second sync.

---

## The three environments (starting point, 20 Nov)

| Environment | Repository | Branch | Kubernetes |
|---|---|---|---|
| Mac (master/reference) | `~/platform-db-macos-rel_v1` | `macos` | minikube |
| Linux, Lima VM `runshore-linux` (4 CPU, 12 GiB, 80 GiB) | `/home/<mac-user>.linux/platform-db-linux-rel_v1` | `linux-k3s` | k3s |
| Windows, WSL2 `RunShore-Ubuntu-24.04` | `/home/<win-user>/platform-db-win-rel_v1` | `wsl-k3s` | k3s |

On Windows, setup had installed all the prerequisites, k3s was Ready, and the Go setup app had passed its tests. But Chrome and Edge showed `ERR_CONNECTION_REFUSED`, while PowerShell on the same laptop got HTTP 200 from `127.0.0.1:5173`.

---

## 1. Windows browser "refused", PowerShell 200 (20–21 Nov)

**Diagnosis:** a read-only check, run from the Mac, looked at the WSL distro state *before* touching WSL, then at the Windows listeners, HTTP, proxy settings, browser policies and antivirus. Then the user tried the browser while the check ran at the same moment.
- There was no proxy, no browser policy, and only Windows Defender. **The firewall was not the cause**, and nothing was changed there.
- On 20 Nov at 21:38 the browser **loaded RunShore** while everything was checked at the same moment. The earlier failures had happened while the stack wasn't running.

**Root cause (21 Nov, 09:00):** after the stack was started over SSH and the session closed, the next check found the distro "up for 00:25". WSL had shut the whole distro down once no session was open, and the stack, **k3s and the databases** went with it. **Fixed in section 4.**

---

## 2. Vite listens on IPv4 loopback in all three repos (21 Nov)

**Symptom:** `http://[::1]:5173/` returned `000` from Windows. The Go backend listens on `127.0.0.1` and `::1`, and the proxy on `*`. Vite was the only service without IPv6.

**Options considered:** `host: '::'` (IPv4 and IPv6, but it also exposes the dev UI, including ADMIN, to the local network on the Mac) or `host: '127.0.0.1'` (loopback only, identical everywhere). **Chosen: `127.0.0.1`.**

**Change:** `ui/frontend/vite.config.js` gained `server.host: '127.0.0.1'`, in Mac, Linux and Windows. It was committed in `738d138`.

**Use:** `http://127.0.0.1:5173/`. The README, setup wizard and some docs still say `localhost:5173`. That works through IPv4 fallback; aligning the text is a later change.

**Tooling lesson:** `wsl.exe` writes some messages in UTF-16. `grep` then treats the whole stream as binary and prints only `Binary file (standard input) matches`. The tools now strip NUL bytes first (`tr -d '\000'`) and use `grep -a`.

---

## 3. Windows 10, and High Contrast (21 Nov)

- WSL NAT mode is the only option on Windows 10; mirrored networking needs Windows 11. The `wslrelay` hop stays. A Windows upgrade would not have fixed the shutdown in section 1.
- The UI then loaded black with white text. Chrome's own tab strip was black with cyan highlights too: Windows **High Contrast** was on and overriding every app. DevTools showed RunShore requesting its normal `#24272B` background. **Left Alt + Left Shift + Print Screen** toggles High Contrast. It was off again by 10:27.

**Evidence:** a screenshot at 09:56 shows the full UI in Chrome on Windows. Platform Status reads LOCAL / KUBERNETES / POSTGRESQL / RUNNING, and a **PostgreSQL DEPLOY on Windows k3s succeeded** (started 09:25, finished in 12 m 04 s, `kubectl` preflight OK).

---

## 4. The stack starts by itself and survives closed sessions (21 Nov)

**Change:** `tools/environments/runshore-stack-autostart.sh`, run from the Mac:

| Where | What |
|---|---|
| Linux VM and Windows WSL | systemd unit `runshore-stack.service` (oneshot, `RemainAfterExit=yes`) runs `manage-stack.sh start` at boot, `After=k3s.service` |
| Windows `.wslconfig` | Adds `[general] instanceIdleTimeout=-1` and `[wsl2] vmIdleTimeout=-1`. `memory=5GB` and `swap=4GB` are kept; a backup is made first. |
| Windows Task Scheduler | `RunShore WSL autostart` boots the distro at logon |
| Windows | `wsl --shutdown` once, so `.wslconfig` takes effect |

**Verified (Windows):** after `wsl --shutdown`, UI 200 from Windows after 30 s. After 45 s with no session open: distro `Running`, HTTP 200. Repeated at 10:32: 200 after 80 s, still 200 after 45 s idle.

**Linux: failed at first, fixed on 23 Nov.** The unit failed with `status=217/USER` ("Failed to determine user credentials"). Lima names the VM user after the Mac account, **`<mac-user>`**; only the home directory carries `.linux` (`/home/<mac-user>.linux`). The earlier handover had them mixed up. The tool now checks the user with `id` and falls back to the repo folder's owner.

**Verified (Linux, 23 Nov 14:41):** the unit runs as `<mac-user>` and is `active`. HTTP 200 inside the VM, and 200 on the Mac through Lima's port forward. The same run was idempotent on Windows: unit identical, `.wslconfig` unchanged, logon task re-registered, `wsl --shutdown` skipped because the UI already answered 200.

**Other tool fixes made the same day:**
- `RESULT=OK` is now reported only when the unit is enabled **and** active. Before, the Linux failure was reported as OK.
- A re-run no longer repeats `wsl --shutdown` when Windows is already set up and serving 200.

**Delivery lesson:** twice, a script reached `~/Downloads` as its *previous* version, because the save picked up the file before the latest edit had landed. Since then every delivered file is checked by content (checksum) on the Mac after saving.

---

## 5. One environment at a time; cloud ownership (21 Nov)

- **Mac + Linux cannot run the UI together.** Lima forwards the VM's 5173, 9999 and 8080 to the Mac's own `127.0.0.1`, the ports the Mac stack uses. Windows is a separate machine and is independent. Working rule: run one of Mac or Linux. Stop the VM (`limactl stop runshore-linux`) to work on the Mac.
- **Cloud deployments are shared, not duplicated.** Each cloud's Terraform state is in one fixed remote location: AWS `s3://dbplat-tfstate-772054156942-eu-west-2`, GCP `dbplat-tfstate-database-assessment-platform` under `gke/dev`, Azure container `tfstate`. The cluster names are fixed: `database-assessment-platform-eks`, `-aks` and `-gke`. Terraform's state lock stops two applies running *at the same moment*. Nothing stops one environment from destroying a cluster another environment deployed.
- **Planned: cloud ownership guard.** It records which environment owns each cloud deployment, blocks Deploy and Destroy from the others, and offers an explicit, confirmed "take ownership". All three clouds get it together. It will be built on the Mac and delivered by repo sync.

---

## 6. Repository sync over GitHub (21 Nov)

**Before:** changes reached Linux and Windows as bundle files (`mac-bundle`, `linux-source` and `previous-wsl` remotes) and WIP snapshots. Windows had no `origin` and no GitHub key; `macos` had never been pushed.

**Change:** `tools/repo-sync.sh` and `docs/repo-sync/README.md`.
- GitHub `the RunShore 1 repository` is the hub; `macos` merges into `linux-k3s` and `wsl-k3s`.
- First run: the Windows SSH key was created in WSL. GitHub's host key was checked against its published Ed25519 fingerprint `SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU`. The key was added as a **deploy key with write access on this repo only**, via `gh`.
- Local edits identical to `macos` are dropped, with a copy kept. Real local work stops the sync for that repo. Conflicts are aborted cleanly. There is no force-push, and `master` is not touched.
- Tested before first use against a simulation: first run, re-run, local work, a branch with its own commit, and a conflict.

**ArgoCD** was considered: it syncs Kubernetes manifests into clusters, not repositories between machines. It may suit deploying workloads from git later.

**Result (11:32):** all three branches at `738d138`. Windows went from `c4770bb`, Linux from `c671c37`.

**Open:** GitHub's `master` is at `e22c737`, a commit the Mac doesn't have. It was left alone until someone decides what `master` should be.

---

## 7. Credentials found in git, untracked (21 Nov)

**Found:** the first sync's merge on Linux listed `tools/client-apps/…/.env` and `wp-config.php`. A check printing key names and value lengths only (never values) confirmed real credentials:
- Django `.env`: DB and admin passwords, secret key
- IDURAR backend `.env`: a `DATABASE` URL with password, and a JWT secret
- WordPress `wp-config.php`: DB password plus 8 auth keys and salts

They were committed in `c4770bb` (19 Nov) and reached GitHub with the sync. **The repository is private**, so there was no public exposure.

**Cause:** `.gitignore`'s `linux-k3s` block `!/tools/**` un-ignores everything under `tools/`. Only `secure.sh` was re-excluded.

**Change (`5067d86`):**
- `.gitignore`: a credentials block at the **very end**. The last matching rule wins, and `/tools/secure.sh` appears twice (lines ~330 and ~405), so "below `/tools/secure.sh`" put the first attempt *before* `!/tools/**`. That attempt rolled itself back with nothing committed.
- The three files were untracked with `git rm --cached` and stay on disk. The setup scripts create them per environment with random values.
- `tools/repo-sync.sh` gained:
  - a **secrets guard**: before every commit and push on the Mac, it stops on any tracked credential-type file (`.env`, `wp-config.php`, keys, `.tfvars`, kubeconfig and similar). The documented exception is the IDURAR frontend `.env`, which holds URLs only.
  - **keep local copies**: when `macos` stops tracking a file that is now ignored, Linux and Windows keep their copy instead of having the merge delete it.

**Result (11:52):** all three at `5067d86`. Linux and Windows kept their three local files, now untracked.

---

## 8. Sync hang on a stopped Lima VM; documents delivered (23 Nov)

**Symptom:** `tools/repo-sync.sh` sat at "0. Reachability" for 30 minutes, and Ctrl+C did nothing.

**Cause:** the Lima VM was stopped. On a stopped instance, `limactl shell` asks "Do you want to start the instance now?" and waits. The check hid its output, so the question was invisible. It was stopped by killing the three processes (`limactl shell`, the script, `tee`) from another tab; nothing had been changed.

**Change:** the check now reads `limactl list --format '{{.Status}}' runshore-linux` first. If the VM isn't `Running`, Linux is skipped with "Start it with: limactl start runshore-linux". `limactl shell` now runs with stdin closed, so it can never wait for input.

**Result:**
- 14:33: Mac `c194728` (these documents, `tools/environments/`, the fix), Windows synced, Linux skipped because the VM was stopped.
- 14:37, VM started: Linux fast-forwarded `5067d86 → c194728`; Mac and Windows were no-ops.
- All three repos are at `c194728`.

**Open:**
- The old values remain in GitHub history. Rotate them if the repo is ever shared or made public.
- `setup-wordpress.sh` needs an existing `wp-config.php`, which a brand-new clone no longer has. Follow-up: create it from `wp-config-sample.php`.

---

## 9. Cloud ownership guard, phase 1 (23 Nov)

**Decisions:**
- The record goes next to the Terraform state.
- Phase 1 covers Deploy and Destroy.
- Ownership changes only by explicit takeover.
- No multi-cloud "session mode": what a reviewer looks for is a complete, evidenced story per cloud, not a mode switch.

**Change:**
- `platform/lib/cloud_owner.sh`, wired into the six cloud orchestrators right after `cloud_platform_access.sh`.
- Infrastructure deploy claims ownership; a verified-clean destroy releases it.

**Tested:** stand-in CLIs, the real edited orchestrators and the real finalize functions, for all three clouds. See `docs/design-decisions/cloud-ownership-guard.md` section 5.

**Open:**
- Live read-only check with the real CLIs (`runshore-owner-livecheck.sh`).
- Phase 2: UI owner display and Take ownership button; failover, workload and restore.

---

## 10. AWS key rotation in ADMIN and setup (23 Nov)

**Symptom:** the AWS keys had been rotated the week before, but ADMIN and the Mac's CLI still held the old pair (key ending `NOEI`):
- The ownership live check showed AWS `cannot read`, while Azure and GCP showed `no owner`.
- `aws configure list` pointed at `~/.aws/credentials`.
- `cloud_login.sh` leaves an existing CLI login alone, even a broken one.
- In ADMIN, the new Key ID failed with `SignatureDoesNotMatch` (checked against the old secret), and the new Secret failed with `InvalidClientTokenId` (checked against the old ID). Neither could be saved.

**Cause:** `POST /api/v1/admin/credentials` checked each AWS field together with the value *stored* for the other one. Setup uses the same endpoint, so a client rotating their key would hit this too.

**Change:** `resolveGroupSave` in `ui/backend/routes/admin_credentials.go`:
1. Check the new value with the stored partner; save it if that works, as before.
2. Otherwise, if a pending new partner is waiting, check the **new pair** and save both.
3. Otherwise, hold the value as pending (memory only, never written to `secrets.env` and never returned) and tell the user to save the other half.

Six unit tests are in `admin_pair_rotation_test.go`.

**Verified on the Mac (Go 1.27.4):** `go vet`, the full `routes` test suite and the six new tests passed, and `go build` succeeded. RunShore was rebuilt with `manage-stack.sh full`. The original file is backed up in `logs/backups/admin-pair-rotation-20261123-155224/`.

**Interim fix used the same day:** `aws configure` with the new key for the Mac's CLI.

---

## Open items after 21 Nov

| Item | Where |
|---|---|
| Laptop reboot test (logon task) -- DONE 24 Nov: PASS after login | `docs/windows-wsl/Windows-WSL2-Runbook.md` section 3 |
| Full UI validation on Windows (screens, 25 console warnings), other databases, observability | Runbook section 8 |
| Cloud ownership guard (AWS, Azure, GCP together) | Section 5 |
| Azure/GCP ADMIN authentication (handover priority 5) | Handover |
| `wp-config.php` for fresh clones | Section 7 |
| `localhost:5173` wording → `127.0.0.1:5173` in README, setup wizard and docs | Section 2 |
| WSL memory towards 12 GiB -- CLOSED 24 Nov: laptop has 8 GB RAM, stays at 5 GB | Runbook section 1 |
| Decide what GitHub `master` should be | Section 6 |
