---
title: Homebrew, launchd services and logs
level: intermediate
minutes: 35
summary: Install tools with Homebrew, see what launchd runs for you, and read the unified log and disk usage.
objectives:
  - Find where Homebrew installs and check its health before installing anything
  - Tell LaunchAgents from LaunchDaemons and list what is loaded without changing it
  - Read recent system log entries and disk usage from the command line
prerequisites:
  - Files, permissions and processes on macOS
environments: [macos, linux]
references:
  - title: Homebrew Installation
    owner: Homebrew project
    url: https://docs.brew.sh/Installation
  - title: brew(1) manual page
    owner: Homebrew project
    url: https://docs.brew.sh/Manpage
  - title: Creating Launch Daemons and Agents
    owner: Apple (Developer archive)
    url: https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html
    note: Archived guide; still the reference for plist locations. `man launchctl` and `man launchd.plist` on your Mac match your macOS version.
  - title: Terminal User Guide
    owner: Apple
    url: https://support.apple.com/guide/terminal/welcome/mac
---

# Homebrew, launchd services and logs

## Homebrew

Homebrew is the open-source package manager most Mac developers use. It installs into its own prefix, so it does not overwrite Apple's tools.

```sh
brew --prefix        # /opt/homebrew on Apple silicon, /usr/local on Intel
brew doctor          # read-only health check: warnings to fix before installing
brew list            # what is installed
brew info jq         # details of one package (formula), without installing it
brew install jq      # state-changing: downloads and installs
```

`brew install` changes your system (it adds files under the prefix); `brew list`, `brew info` and `brew doctor` only read. Homebrew's own documentation explains the prefix choice and how to add it to your `PATH`.

::: linux
On Linux you normally use the distribution's package manager instead: `apt` on Debian and Ubuntu, `dnf` on Fedora and RHEL. Homebrew also runs on Linux, but system packages are the usual choice on servers.
:::

## launchd: what runs in the background

macOS starts background jobs with **launchd**. Each job is described by a property list (`.plist`):

| Folder | Runs as | Starts when |
|---|---|---|
| `~/Library/LaunchAgents` | you | you log in |
| `/Library/LaunchAgents` | each user | any user logs in |
| `/Library/LaunchDaemons` | root (or a set user) | the Mac boots |

Read-only ways to look:

```sh
ls ~/Library/LaunchAgents /Library/LaunchDaemons
launchctl list | head               # jobs loaded for you: PID, last exit status, label
launchctl print gui/$(id -u) | head -40   # details of your login session's domain
brew services list                  # Homebrew services, which are launchd jobs underneath
```

Loading, unloading or editing a plist is a **configuration change** that can start or stop software at every login. Look first; change only jobs you installed.

::: linux
Linux uses **systemd** instead: units in `/etc/systemd/system` and `/lib/systemd/system`, listed with `systemctl list-units --type=service`. The Linux lessons cover it.
:::

## Logs

macOS keeps one **unified log**. Read it without changing anything:

```sh
log show --last 10m --predicate 'process == "launchd"' --style compact
log stream --level info --predicate 'process == "sshd"'   # live; Ctrl-C to stop
```

`--last 10m` limits the time window; `--predicate` filters (here by process name). The Console app shows the same log. On Linux, the equivalent is `journalctl`.

## Disk space

```sh
df -h /                  # free space on the startup volume, human-readable
du -sh ~/Downloads       # total size of one folder
diskutil list            # disks and APFS volumes
```

`du` on a large folder can take a while but changes nothing.

::: linux
On Linux use `df -h`, `du -sh` and `lsblk` (block devices) instead of `diskutil`.
:::

## Common mistakes

- Running `sudo brew ...`: Homebrew refuses to run as root by design.
- Deleting a plist to stop a job without unloading it first, leaving launchd confused until the next reboot.
- Filling the disk with container images or logs: check `df -h` before large downloads.

## In RunShore

RunShore's macOS installer (`scripts/install/install_prereqs_macos.sh`) downloads ready-made vendor builds first (Go, Node.js, kubectl, minikube, Helm, the AWS CLI, jq) and uses Homebrew only for the rest, such as Terraform, the gcloud and Azure CLIs, Ansible, psql and mysql. Its header comment explains why. Docker Desktop and minikube images take a lot of disk, so `df -h` is a useful first check when a local deploy fails.

## Quiz

### Where does Homebrew install on an Apple silicon Mac?
- [x] `/opt/homebrew`
- [ ] `/usr/bin`
- [ ] `/Applications/Homebrew`
Explanation: `brew --prefix` prints `/opt/homebrew` on Apple silicon and `/usr/local` on Intel Macs. `/usr/bin` holds Apple's own tools.

### A job must run as root when the Mac boots. Where does its plist go?
- [ ] `~/Library/LaunchAgents`
- [ ] `/Library/LaunchAgents`
- [x] `/Library/LaunchDaemons`
Explanation: Daemons start at boot and can run as root; agents run in a user's login session.

### Which of these commands changes the system?
- [ ] `brew doctor`
- [ ] `launchctl list`
- [x] `brew install jq`
Explanation: `brew install` downloads and installs files. The other two only read and report.

## Exercises

### E1. Audit your background jobs
Kind: read-only
List the plists in `~/Library/LaunchAgents` and run `launchctl list | head -20`. Pick one job, say what it belongs to and how you found out, and explain why you would not delete its plist to stop it.
Good answer: Uses `ls ~/Library/LaunchAgents` and `launchctl list`; identifies a job by its label (reverse-DNS name) and finds the app or vendor; explains that a job should be unloaded/disabled through the app or `launchctl` rather than deleting the plist, and that changing jobs is a configuration change. Nothing is modified.

### E2. Check disk space before a big download
Kind: read-only
Show how much free space your startup disk has and which folder in your home directory is largest. Give the commands and explain the flags.
Good answer: `df -h /` (human-readable sizes) and `du -sh ~/*` or a `du -sh` per folder (summary, human-readable), optionally sorted with `sort -h`; explains -h and -s; notes du is read-only and may need time on large folders.
