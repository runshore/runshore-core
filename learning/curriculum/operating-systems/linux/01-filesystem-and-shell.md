---
title: The Linux filesystem and shell
level: beginner
minutes: 25
summary: Find your way around a Linux system, identify the distribution, and use the GNU tools and their help.
objectives:
  - Name the main top-level directories and what belongs in each
  - Identify the distribution, kernel and shell of a Linux machine or container
  - Get help from man pages and --help, and know which project documents a tool
prerequisites:
  - Terminal, iTerm2 and your shell (macOS) or any Linux terminal
environments: [macos, linux]
references:
  - title: Filesystem Hierarchy Standard 3.0
    owner: The Linux Foundation
    url: https://refspecs.linuxfoundation.org/FHS_3.0/fhs/index.html
  - title: GNU Coreutils manual
    owner: GNU Project
    url: https://www.gnu.org/software/coreutils/manual/html_node/index.html
  - title: Bash Reference Manual - Bash Startup Files
    owner: GNU Project
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Startup-Files.html
---

# The Linux filesystem and shell

## One tree

Linux has a single directory tree starting at `/`. Disks and partitions are **mounted** into it; there are no drive letters. The **Filesystem Hierarchy Standard (FHS)**, published by the Linux Foundation, describes what each top-level directory is for:

| Directory | Holds |
|---|---|
| `/etc` | System configuration files |
| `/home/<user>` | Users' home directories (`/root` for the root user) |
| `/usr/bin`, `/usr/sbin` | Installed programs (on many distributions `/bin` now points here) |
| `/var/log` | Log files |
| `/var/lib` | Programs' persistent data (for example `/var/lib/postgresql`) |
| `/tmp` | Temporary files, often cleared at boot |
| `/opt` | Add-on software installed as one bundle |
| `/proc`, `/sys` | Virtual files the kernel creates: live process and device information |

## What am I running on?

```sh
cat /etc/os-release      # distribution name and version
uname -r                 # kernel release
echo "$SHELL"            # login shell
id                       # your user, groups and IDs
```

All four are read-only. `/etc/os-release` is a plain text file of `KEY=value` lines, so scripts can read it too.

::: macos
On a Mac, `/etc/os-release` and `/proc` do not exist. Use `sw_vers` for the macOS version and `uname -r` for the Darwin kernel release. Home folders are under `/Users`, not `/home`.
:::

::: linux
Inside a container you see the container image's distribution in `/etc/os-release`, but `uname -r` reports the **host's** kernel: containers share the kernel of the machine (or VM) they run on.
:::

## GNU tools and getting help

Most Linux command-line tools come from the **GNU Project** (coreutils such as `ls`, `cp`, `chmod`, `df`; also `grep`, `sed` and Bash). Others come from their own projects: `ps` and `top` from procps, `ip` and `ss` from iproute2, `systemctl` from systemd.

```sh
ls --help | head        # GNU tools accept --help
man ls                  # full manual page (q to quit)
man -k partition        # search manual page descriptions
type ls                 # alias, builtin or file?
```

Container images are often minimal and may have no manual pages or even no `man` command; the online manuals listed in this lesson's references cover the same tools.

## Shell start-up in brief

When Bash starts as a **login** shell it reads `/etc/profile` and then the first of `~/.bash_profile`, `~/.bash_login` or `~/.profile`; an interactive **non-login** shell reads `~/.bashrc`. That is why a variable set in `~/.bashrc` can be missing in an SSH login session unless `~/.bash_profile` sources `~/.bashrc`. The Bash manual's "Bash Startup Files" section is the authority.

## Common mistakes

- Looking for logs only in files: many systems keep them in the systemd journal (`journalctl`).
- Assuming a container has the same tools as a full server: images are often stripped down.
- Editing files in `/etc` without a backup copy.

## In RunShore

RunShore's databases run in Linux containers and Kubernetes pods, even on a Mac (through Docker Desktop or minikube's VM). When you open a shell in a database pod, these commands tell you which distribution and user you are working with before you run anything else.

## Quiz

### Where do Linux log files usually live?
- [ ] `/etc/log`
- [x] `/var/log`
- [ ] `/usr/log`
Explanation: The FHS puts variable data, including logs, under `/var`. Many systems also keep logs in the systemd journal.

### Inside a container, `uname -r` shows...
- [ ] the container image's kernel
- [x] the host's kernel
- [ ] nothing: containers have no kernel
Explanation: Containers share the host kernel. `/etc/os-release` shows the image's distribution; `uname -r` shows the kernel actually running.

### Which file does an interactive, non-login Bash read?
- [x] `~/.bashrc`
- [ ] `~/.bash_profile`
- [ ] `/etc/os-release`
Explanation: Login shells read `/etc/profile` and the first of `~/.bash_profile`, `~/.bash_login`, `~/.profile`; interactive non-login shells read `~/.bashrc`.

## Exercises

### E1. Identify a system
Kind: read-only
On any Linux machine or in a container (for example `docker run --rm -it ubuntu bash`, which is removed on exit), show the distribution, kernel release and current user. Paste the commands and output, and explain any difference you would expect between the container and the host.
Good answer: Uses `cat /etc/os-release`, `uname -r` and `id`/`whoami`; explains that the distribution comes from the image while the kernel is the host's (on a Mac, the Docker Desktop VM's Linux kernel); notes `--rm` removes the container afterwards so nothing is left behind.

### E2. Find the right documentation
Kind: read-only
For `chmod`, `ss` and `systemctl`, say which project maintains each tool and where its official manual is.
Good answer: chmod - GNU coreutils (GNU Project manual or `man chmod`); ss - iproute2 (`man ss`, man7.org ss(8)); systemctl - systemd project (freedesktop.org systemd manual pages). Distinguishes official project documentation from tutorials.
