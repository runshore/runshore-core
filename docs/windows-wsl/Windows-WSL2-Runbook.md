# Windows (WSL2) runbook

How RunShore runs on the Windows laptop, how it stays up, and how to check it.

- **Environment:** Windows laptop → WSL2 → Ubuntu 24.04 → k3s → RunShore
- **Repository:** `/home/<win-user>/platform-db-win-rel_v1`, branch `wsl-k3s`
- **Kept in step with the Mac by:** `tools/repo-sync.sh` (see `docs/repo-sync/README.md`)
- **Change record:** `docs/history/2026-W47-environments-and-repo-sync.md`

---

## 1. The environment

| Item | Value |
|---|---|
| Laptop | `<laptop-name>`, reached from the Mac as `ssh runshore-laptop` (192.0.2.10), Windows user `<win-user>` |
| Windows | Windows 10 (build 19045) |
| WSL | WSL 3.0.5, kernel 6.18, **NAT networking** (Windows 10 has no "mirrored" mode) |
| Distro | `RunShore-Ubuntu-24.04` (Ubuntu 24.04 LTS), Linux user `<win-user>`, **systemd on** (`/etc/wsl.conf`: `[boot] systemd=true`) |
| Kubernetes | k3s v1.37.2+k3s1, containerd, node `<laptop-name>`, storage classes `local-path` (default) and `standard` |
| WSL memory | `.wslconfig`: `memory=5GB`, `swap=4GB`. The laptop has 8 GB RAM, so 5 GB is the most WSL can have (Windows needs the rest). 12 GiB is recommended for the full platform and needs a 16 GB laptop. Check or change: `tools/environments/runshore-wsl-memory.sh` (from the Mac). |
| RunShore | Vite UI `127.0.0.1:5173`, Go backend `127.0.0.1:8080` and `[::1]:8080`, Node proxy `*:9999` |
| Browser | Chrome or Edge **on Windows**. No browser inside WSL. |

**Open the UI at:** `http://127.0.0.1:5173/`

---

## 2. How to get in

From the **Mac** (one command, no interactive session):
```bash
ssh runshore-laptop 'wsl.exe -d RunShore-Ubuntu-24.04 --user <win-user> --exec /bin/bash -lc "cd /home/<win-user>/platform-db-win-rel_v1 && git status --short"'
```

On the **laptop**, from PowerShell:
```powershell
wsl.exe -d RunShore-Ubuntu-24.04 --user <win-user>
```

**Quoting through SSH, Windows and WSL is fragile.** Long one-liners pasted into a terminal get mangled; on 21 Nov, `-lc "echo …` arrived as `-lecho …` and Windows `cmd` ran fragments. RunShore's tools send multi-line scripts **base64-encoded**. The text is only letters and digits, so nothing on the route changes it. `base64 -d | bash` unpacks it inside WSL. The scripts under `tools/environments/` and `tools/repo-sync.sh` all work this way.

---

## 3. How RunShore stays up

### The problem (found 21 Nov 2026)
WSL **shuts a distro down a few seconds after the last session closes**; the default idle timeout is about 15 s. Everything inside stops with it: Vite, the Go backend, the proxy, **and k3s with its databases**. The evidence:
- RunShore was started over SSH, and the UI worked while that session was open.
- When the SSH session closed, the distro stopped. The next check found the distro had been "up for 00:25", having just been started again from cold, and nothing was listening on 5173, 9999 or 8080.
- So the browser showed `ERR_CONNECTION_REFUSED`, while PowerShell had got HTTP 200 a moment earlier.

### The fix: three parts

| Part | Where | What it does |
|---|---|---|
| `runshore-stack.service` | WSL, `/etc/systemd/system/` | systemd runs `scripts/runtime/manage-stack.sh start` as `<win-user>` every time the distro boots (`After=k3s.service`) |
| Idle timeouts | Windows, `C:\Users\<win-user>\.wslconfig` | `[general] instanceIdleTimeout=-1` and `[wsl2] vmIdleTimeout=-1`, so WSL no longer shuts the distro down when no session is open |
| Logon task | Windows Task Scheduler, `RunShore WSL autostart` | At logon, runs `%LOCALAPPDATA%\RunShore\runshore-logon.ps1` (hidden): boots the distro, waits for the UI (up to 5 min), then opens `http://127.0.0.1:5173/` in Chrome (default browser if Chrome is missing). Log: `%LOCALAPPDATA%\RunShore\runshore-logon.log`. Update only the Windows part: `RUNSHORE_ONLY=windows bash tools/environments/runshore-stack-autostart.sh` (from the Mac). |

The unit:
```ini
[Unit]
Description=RunShore application stack (Node proxy :9999, Vite UI :5173, Go backend :8080)
After=network-online.target k3s.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
User=<win-user>
WorkingDirectory=/home/<win-user>/platform-db-win-rel_v1/scripts/runtime
ExecStart=/bin/bash -lc '/home/<win-user>/platform-db-win-rel_v1/scripts/runtime/manage-stack.sh start'
ExecStop=/bin/bash -lc '/home/<win-user>/platform-db-win-rel_v1/scripts/runtime/manage-stack.sh stop'
TimeoutStartSec=300

[Install]
WantedBy=multi-user.target
```
`Type=oneshot` with `RemainAfterExit=yes` keeps the started processes in the unit's control group after `manage-stack.sh` exits. `systemctl status` lists them: proxy, `npm run dev`, Vite and the Go binary.

**Installed by:** `tools/environments/runshore-stack-autostart.sh`, run from the Mac. It is idempotent. On a re-run where `.wslconfig` is already set and the UI already answers 200, it does **not** run `wsl --shutdown`.

**Verified on 21 Nov 2026:**
- After `wsl --shutdown`, the distro booted from the first `wsl.exe` call, systemd started the stack, and Windows got HTTP 200 after 30 s (80 s on the second run).
- After 45 s with **no** session open, the distro was still `Running` and the UI still answered 200.

**Verified 24 Nov 2026:** laptop rebooted (07:56); after login the logon task ran (08:03, result 0), `runshore-stack.service` was active, k3s active, UI HTTP 200 from Windows. The task fires only when `<win-user>` logs in; without a login WSL does not start. Check: `tools/environments/runshore-win-reboot-diag.sh` (read-only, from the Mac).

---

## 4. IPv4, IPv6 and `127.0.0.1`

- `127.0.0.1` is the IPv4 loopback address, `::1` the IPv6 one. `localhost` can resolve to either, and browsers often try `::1` first.
- Before 21 Nov, Vite listened on `127.0.0.1` only, while the Go backend listens on both addresses and the proxy on all. `http://[::1]:5173/` failed, and `localhost:5173` worked only through IPv4 fallback.
- **Decision (21 Nov):** set `server.host: '127.0.0.1'` in `ui/frontend/vite.config.js` in **all three repos**: loopback only, and the same on every platform. The rejected alternative, `'::'`, would also expose the dev UI, including ADMIN, to the local network on the Mac.
- **Always use `http://127.0.0.1:5173/`.** `http://[::1]:5173/` returning `000` is expected.
- Through WSL NAT mode, Windows reaches WSL's loopback via `wslrelay.exe`. You'll see it as the owner of ports 5173, 9999 and 8080 in `Get-NetTCPConnection`.

---

## 5. Everyday operations

All of these run **inside WSL** (`wsl.exe -d RunShore-Ubuntu-24.04 --user <win-user>`):

| Task | Command |
|---|---|
| Stack status | `systemctl status runshore-stack.service` or `scripts/runtime/manage-stack.sh status` |
| Restart the app (no rebuild) | `sudo systemctl restart runshore-stack.service` |
| Stop the app | `sudo systemctl stop runshore-stack.service` |
| Rebuild after Go changes | `scripts/runtime/manage-stack.sh full` |
| Service log | `journalctl -u runshore-stack.service -n 50 --no-pager` |
| App logs | `logs/` in the repo (`frontend-ui.log`, `proxy-daemon.log`, …) |

**Health check from the Mac** (read-only):
```bash
bash ~/platform-db-macos-rel_v1/tools/environments/runshore-win-stack-check.sh
```
It shows the distro uptime, the RunShore processes, listeners and HTTP inside WSL, and HTTP from Windows, then gives a verdict. The log goes to the clipboard.

---

## 6. Known behaviour and issues

| Seen | Meaning | Action |
|---|---|---|
| `wsl: Failed to start the systemd user session for '<win-user>'` | WSL warning when it starts a distro from cold; per-user services fail to start. RunShore doesn't use them. | None. `journalctl --user` if it ever matters. |
| UI loads black with white text; Chrome's own tabs also black with cyan highlights | Windows **High Contrast** is on: Windows overrides every app's colours. RunShore's real background is dark slate `#24272B`. | **Left Alt + Left Shift + Print Screen** toggles it, or **Settings → Ease of Access → High contrast**. |
| `ERR_CONNECTION_REFUSED` in the browser | Nothing is listening on 5173: the distro or the stack is down | Run the health check (section 5). Check `systemctl status runshore-stack.service`. |
| PowerShell output full of `#< CLIXML` / `<Objs …>` | PowerShell progress records over SSH | Harmless. The tools set `$ProgressPreference='SilentlyContinue'`. |
| `manage-stack.sh` prints ACTIVE but nothing listens | The script reports start-up, not a port or HTTP check | Trust `ss -ltn` and `curl` (the health check), not the ACTIVE line |

**Windows 10 limits:** only NAT networking, so the `wslrelay` hop always exists. Windows 10 is past end of normal support; this build is still receiving patches. Upgrading to Windows 11 would allow mirrored networking but would **not** remove the need for section 3.

---

## 7. Screenshots from the laptop

**Windows key + Print Screen** saves a screenshot. On this laptop the screenshot went to a custom folder, `Pictures\Runshore`, not `Pictures\Screenshots`. To copy the newest one to the Mac (run on the Mac):
```bash
ssh runshore-laptop 'powershell -NoProfile -Command "$f = Get-ChildItem -Path $env:USERPROFILE\Pictures\Runshore -Include *.png,*.jpg -Recurse | Sort-Object LastWriteTime | Select-Object -Last 1; Copy-Item $f.FullName $env:USERPROFILE\runshore-win-screen.png -Force"' && scp runshore-laptop:runshore-win-screen.png ~/Downloads/
```
Alternatively, share the folder over SMB and mount it on the Mac: Finder → **Go → Connect to Server…** (Cmd+K) → `smb://192.0.2.10`.

---

## 8. Status (21 Nov 2026)

| Item | Status |
|---|---|
| Prerequisites (Go, Node, kubectl, k3s, Helm, Terraform, cloud CLIs, DB clients) | Installed by `setup/setup.sh` → `install_prereqs_linux.sh` (14 installed, 3 present, 0 failed) |
| k3s node and system pods | Ready |
| Go setup app tests and build | Passed (`ok platform/setup`) |
| UI in Windows Chrome | **Working:** React mounted, backend answering, Platform Status populated |
| PostgreSQL DEPLOY on k3s from the UI | **Succeeded** (21 Nov, 09:25, 12 m 04 s, `kubectl` preflight OK) |
| Stack survives closed sessions | **Verified** (section 3) |
| Laptop reboot → stack back | PASS 24 Nov 2026 (after login; logon task result 0, UI 200) |
| Full UI validation (ADMIN, assessment, database and observability screens, console errors) | **Open**; DevTools showed 25 console warnings to review |
| Other databases, observability, cloud scopes on Windows | Not yet tested |
| WSL memory towards 12 GiB | Not possible: laptop has 8 GB RAM; stays at 5 GB (checked 24 Nov 2026 with `tools/environments/runshore-wsl-memory.sh`) |
