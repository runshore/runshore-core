# RunShore for Windows (containerd edition) — testing build

`RunShore-Setup-<version>.exe` installs RunShore on a Windows 10/11 PC with WSL 2. It is built from
`RunShore.iss` in this folder with Inno Setup 6. The build is unsigned (testing only), so Windows
SmartScreen warns on first run: choose **More info → Run anyway**.

## What Setup does

1. Copies the Windows install scripts and the launcher to `C:\Program Files\RunShore`.
2. Adds Start menu items (below).
3. On the last page (ticked): opens a window and runs `install_runshore_windows.ps1`:
   - prepares Windows (WSL 2, Ubuntu 24.04 as `RunShore-Ubuntu-24.04`, systemd, `.wslconfig`, logon task);
   - **code from GitHub**: makes a read-only deploy key inside the distro and shows its public key.
     Add it once at `https://github.com/runshore/runshore-v2-containerd/settings/keys` (write access
     unticked), then answer `y`. GitHub's host key is checked against its published fingerprint;
   - clones `work/containerd-runtime` and proves it equals GitHub;
   - runs `setup/setup.sh` (k3s, tools, the optional SAP ASE question, the RunShore service).
4. Autostart (ticked by default while testing): at Windows logon RunShore starts and opens in Chrome.

RunShore does not download, bundle or redistribute SAP installation media.

## Start menu

| Item | What it does |
| --- | --- |
| Open RunShore | starts the distro if needed, waits for the UI, opens it |
| Start RunShore | starts the distro, resumes k3s and paused databases, opens the UI |
| Stop RunShore | pauses databases, stops k3s and the RunShore stack, stops the distro (data kept) |
| RunShore status | distro state, Kubernetes node, UI |
| Repair RunShore | runs the installer again as administrator (nothing removed) |
| RunShore logs | opens `%USERPROFILE%\RunShore\logs` |
| Back up and remove the RunShore distro | exports it with SHA256, removes it after you type REMOVE |

## Uninstall

Removes the app and the logon task. It asks whether to also back up and remove the RunShore distro
(default: no). Other WSL distros, such as `RunShore-Customer-Ubuntu-24.04`, are never touched.
