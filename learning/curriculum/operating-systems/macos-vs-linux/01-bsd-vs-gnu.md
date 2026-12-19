---
title: BSD versus GNU tools, and scripts that run on both
level: intermediate
minutes: 30
summary: The command differences between macOS and Linux that break scripts, and how to write portable ones.
objectives:
  - Recognise common BSD versus GNU option differences
  - Compare how macOS and Linux manage services, packages and paths
  - Write scripts that detect the platform or avoid non-portable options
prerequisites:
  - Bash scripting basics
  - The Linux filesystem and shell
environments: [macos, linux]
references:
  - title: GNU Coreutils manual
    owner: GNU Project
    url: https://www.gnu.org/software/coreutils/manual/html_node/index.html
  - title: GNU sed manual
    owner: GNU Project
    url: https://www.gnu.org/software/sed/manual/sed.html
  - title: sed(1)
    owner: FreeBSD project (BSD sed, as on macOS)
    url: https://man.freebsd.org/sed(1)
    note: macOS's command-line tools largely come from FreeBSD; man <command> on your Mac shows the exact version installed.
  - title: Terminal User Guide
    owner: Apple
    url: https://support.apple.com/guide/terminal/welcome/mac
---

# BSD versus GNU tools, and scripts that run on both

## Same names, different tools

macOS's command-line tools mostly come from **BSD** (largely FreeBSD). Linux distributions use the **GNU** versions. The names match; many options do not.

| Task | macOS (BSD) | Linux (GNU) |
|---|---|---|
| Edit a file in place | `sed -i '' 's/a/b/' f` | `sed -i 's/a/b/' f` |
| Date one day ago | `date -v-1d +%F` | `date -d '1 day ago' +%F` |
| File size in bytes | `stat -f %z f` | `stat -c %s f` |
| Coloured `ls` | `ls -G` | `ls --color=auto` |
| Long options like `--help` | often not accepted | accepted |
| `find ... -printf` | not available | available |
| Perl regex in grep (`grep -P`) | not available | available |

When a command copied from the web fails on a Mac with `illegal option`, this is usually why. On your Mac, `man <command>` describes the version you actually have.

## Beyond single commands

| | macOS | Linux |
|---|---|---|
| Services | launchd (`launchctl`) | systemd (`systemctl`) |
| Logs | `log show`, Console | `journalctl`, `/var/log` |
| Packages | Homebrew (`brew`) | `apt`, `dnf` |
| Home folders | `/Users/<name>` | `/home/<name>` |
| Process information | `ps`, `lsof` (no `/proc`) | `ps`, `/proc`, `ss` |
| Filesystem names | case-insensitive by default (APFS) | case-sensitive |
| Default shell | zsh | usually Bash |

The case difference matters: on a Mac `Config.yaml` and `config.yaml` are the same file by default; on Linux they are two files. A script that works on your Mac can fail in a Linux container because of a filename's case.

## Writing portable scripts

**1. Avoid the differences when you can.** Write the edited file to a new path instead of `sed -i`; use `wc -c < f` for a file's size; use POSIX options that both versions share.

**2. Detect the platform when you cannot.**

```bash
case "$(uname -s)" in
  Darwin) size=$(stat -f %z "$f") ;;
  Linux)  size=$(stat -c %s "$f") ;;
  *)      echo "unsupported OS: $(uname -s)" >&2; exit 1 ;;
esac
```

`uname -s` prints `Darwin` on macOS and `Linux` on Linux.

**3. Or detect the feature.** Test what the tool supports rather than which system you are on:

```bash
if date -d '1 day ago' +%F >/dev/null 2>&1; then
  yesterday=$(date -d '1 day ago' +%F)      # GNU date
else
  yesterday=$(date -v-1d +%F)               # BSD date
fi
```

::: macos
You can install the GNU tools on a Mac with Homebrew (`brew install coreutils gnu-sed`). They are installed with a `g` prefix (`gdate`, `gstat`, `gsed`) so Apple's versions keep working. Do not make a shared script depend on them unless everyone has them.
:::

::: linux
On Linux, check whether a script was written on a Mac: `sed -i ''`, `date -v` and `stat -f` will fail here.
:::

## Host versus container

A command can run on your Mac (BSD tools, macOS paths) or inside a container or pod (Linux, GNU or BusyBox tools, the image's paths). Always know which side a line runs on. `docker exec`, `kubectl exec` and `minikube ssh` move you to the Linux side.

## Common mistakes

- Testing a script only on a Mac when it will run in a Linux container (or the reverse).
- Relying on `/proc` in a script that also runs on macOS.
- Two files differing only by case: fine on Linux, a clash on a Mac.

## In RunShore

RunShore's scripts run on your Mac (the orchestration) and inside Linux pods and containers (commands sent with `kubectl exec` or `docker exec`), so they meet both BSD and GNU tools. Several of them use feature detection for `sed -i`. Look at the second line of `observability/newrelic/deploy/kubernetes/patch_network.sh`:

```bash
sed_inplace() { if sed --version >/dev/null 2>&1; then sed -i "$@"; else sed -i '' "$@"; fi; }
```

Only GNU sed understands `--version`, so the function uses the GNU form on Linux and the BSD form on a Mac.

## Quiz

### Which command prints yesterday's date on macOS?
- [ ] `date -d '1 day ago' +%F`
- [x] `date -v-1d +%F`
- [ ] `date --yesterday`
Explanation: BSD `date` adjusts with `-v`; `-d` is the GNU option and fails on a Mac.

### `uname -s` prints `Darwin`. Where is the script running?
- [x] macOS
- [ ] Linux
- [ ] Inside a Linux container on a Mac
Explanation: Darwin is the macOS kernel. Inside a container on a Mac, `uname -s` reports Linux because the container runs on Docker Desktop's Linux VM.

### Why can a script that works on a Mac fail in a Linux container because of `Config.yaml`?
- [ ] Linux cannot read YAML
- [x] Linux filenames are case-sensitive; macOS is case-insensitive by default
- [ ] Containers have no files
Explanation: On the Mac `config.yaml` also matches `Config.yaml`; on Linux they are different files.

## Exercises

### E1. Port a command
Kind: read-only
This GNU command prints a file's size in bytes: `stat -c %s backup.tar`. Write a version that works on both macOS and Linux, and explain how you chose between the two approaches in this lesson.
Good answer: Either the portable `wc -c < backup.tar` (avoids the difference) or a `uname -s` case statement / feature test using `stat -f %z` on macOS and `stat -c %s` on Linux; explains why avoiding the difference is simplest; quotes the filename.

### E2. Find the portability bugs
Kind: read-only
A teammate's script contains `sed -i 's/old/new/' app.conf`, `date -d "$start" +%s` and `ls /proc/$pid`. It must run on macOS and in a Debian container. List each problem and a portable fix.
Good answer: sed -i differs (BSD needs `''`) - write to a temp file then move, or detect the platform; GNU date -d is not on macOS - use BSD `date -j -f` with a format, or a feature test; /proc does not exist on macOS - use `ps -p "$pid"` or `kill -0 "$pid"`. Notes testing on both platforms.
