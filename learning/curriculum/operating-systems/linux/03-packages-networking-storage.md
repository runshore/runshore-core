---
title: Packages, networking, storage and scheduled jobs
level: intermediate
minutes: 35
summary: Install software with apt or dnf, inspect network and DNS, check disks, and read scheduled jobs.
objectives:
  - Find, inspect and install packages with the distribution's package manager
  - Show addresses, routes, listening ports and DNS resolution
  - Check disk usage and block devices, and read a crontab entry
prerequisites:
  - Users, processes and systemd services
environments: [macos, linux]
references:
  - title: apt(8)
    owner: Debian project
    url: https://manpages.debian.org/unstable/apt/apt.8.en.html
  - title: DNF Command Reference
    owner: DNF project (Fedora / Red Hat)
    url: https://dnf.readthedocs.io/en/latest/command_ref.html
    note: Fedora 41 and later ship DNF5, which keeps the common commands.
  - title: ip(8)
    owner: Linux man-pages project (iproute2 page)
    url: https://www.man7.org/linux/man-pages/man8/ip.8.html
  - title: ss(8)
    owner: Linux man-pages project (iproute2 page)
    url: https://man7.org/linux/man-pages/man8/ss.8.html
  - title: crontab(5)
    owner: Linux man-pages project
    url: https://www.man7.org/linux/man-pages/man5/crontab.5.html
  - title: GNU Coreutils manual (df, du)
    owner: GNU Project
    url: https://www.gnu.org/software/coreutils/manual/html_node/index.html
---

# Packages, networking, storage and scheduled jobs

## Packages

Each distribution family has its own package manager:

| Task | Debian / Ubuntu (`apt`) | Fedora / RHEL (`dnf`) |
|---|---|---|
| Refresh the package lists | `sudo apt update` | (automatic) |
| Search | `apt search jq` | `dnf search jq` |
| Details | `apt show jq` | `dnf info jq` |
| Install | `sudo apt install jq` | `sudo dnf install jq` |
| What is installed | `apt list --installed` | `dnf list --installed` |

Search, show and list are read-only. Install, upgrade and remove change the system and need `sudo`. In a Dockerfile, install packages at build time rather than inside a running container, so the result is repeatable.

::: macos
On a Mac the equivalent is Homebrew: `brew search`, `brew info`, `brew install`, `brew list`.
:::

## Networking

```sh
ip -br addr              # interfaces and addresses, one line each
ip route                 # routing table; "default via" is the gateway
ss -ltn                  # listening TCP ports, numeric
getent hosts example.com # resolve a name the way programs on this host do
cat /etc/resolv.conf     # DNS servers in use (may point to a local resolver)
```

`ip` and `ss` come from the **iproute2** project and replace the older `ifconfig` and `netstat`. `getent hosts` follows the system's name-service order (`/etc/hosts`, then DNS), which is what applications see; `dig` and `nslookup` query DNS directly and can give different answers.

::: macos
On macOS use `ifconfig` (still current there), `netstat -rn` for routes, `lsof -nP -iTCP -sTCP:LISTEN` for listening ports and `scutil --dns` for DNS settings. `ip` and `ss` are not installed.
:::

## Storage

```sh
df -h                    # free space per mounted filesystem
du -sh /var/log          # size of one directory (may need sudo)
lsblk                    # disks, partitions and where they are mounted
findmnt /                # what is mounted at /
```

A full filesystem stops databases from writing: check `df -h` early when a service fails. Freeing space by deleting files is destructive; prefer the application's own clean-up (log rotation, old backups) and check what a file is first.

## Scheduled jobs (cron)

```sh
crontab -l               # your scheduled jobs (read-only)
ls /etc/cron.d           # system jobs
systemctl list-timers    # systemd timers, the modern alternative
```

A crontab line has five time fields and a command:

```text
# minute hour day-of-month month day-of-week  command
  30     2    *            *     1-5          /usr/local/bin/backup.sh
```

This runs at 02:30 on Monday to Friday. `crontab -e` edits your jobs: a configuration change that runs unattended, so test the command by hand first and log its output.

## Common mistakes

- Running `apt upgrade` on a production host without a plan: it can restart services.
- Testing DNS with `dig` and assuming applications see the same answer.
- Cron jobs that work by hand but fail on schedule because cron runs with a minimal `PATH`: use full paths.

## In RunShore

RunShore's Kubernetes pods report storage problems through the database (for example a full volume stopping writes). `df -h` inside the pod shows the volume's free space, and `ss -ltn` (where installed) confirms the database is listening on its port.

## Quiz

### Which command shows listening TCP ports on Linux?
- [x] `ss -ltn`
- [ ] `ip route`
- [ ] `lsblk`
Explanation: `ss -l` shows listening sockets, `-t` limits to TCP, `-n` prints numbers instead of names.

### When does `30 2 * * 1-5` run?
- [ ] Every 30 minutes on weekdays
- [x] At 02:30, Monday to Friday
- [ ] On the 30th of every second month
Explanation: The fields are minute, hour, day of month, month and day of week; 1-5 is Monday to Friday.

### Which command changes the system?
- [ ] `apt show jq`
- [ ] `dnf search jq`
- [x] `sudo apt install jq`
Explanation: Installing adds files and can run package scripts. Show and search only read.

## Exercises

### E1. Diagnose "cannot connect"
Kind: read-only
An application on a Linux host cannot connect to a database at `db.internal:5432`. List the read-only checks you would run, in order, and what each tells you.
Good answer: Resolve the name (`getent hosts db.internal`), check routes/interfaces (`ip -br addr`, `ip route`), test the port (e.g. `nc -vz db.internal 5432` or bash `/dev/tcp`), on the database host check it is listening (`ss -ltn 'sport = :5432'`) and the service state/logs; mentions firewalls/security groups; no changes made.

### E2. Write and explain a cron line
Kind: configuration
Write a crontab line that runs `/usr/local/bin/cleanup.sh` at 03:15 every Sunday and appends its output and errors to `/var/log/cleanup.log`. Explain each field and what you would test before adding it.
Good answer: `15 3 * * 0 /usr/local/bin/cleanup.sh >> /var/log/cleanup.log 2>&1` (Sunday is 0 or 7); explains fields and `2>&1`; tests the script by hand with the same user, uses full paths, checks the log file is writable, and notes `crontab -e` is a configuration change.
