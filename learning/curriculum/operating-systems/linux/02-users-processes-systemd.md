---
title: Users, processes and systemd services
level: intermediate
minutes: 35
summary: Work with users and groups, inspect and signal processes, and manage services and their logs with systemd.
objectives:
  - Inspect users, groups and permissions, and use sudo deliberately
  - Find processes and choose the right signal to stop one
  - Check a service's state and read its logs with systemctl and journalctl
prerequisites:
  - The Linux filesystem and shell
  - Files, permissions and processes on macOS (permission strings)
environments: [macos, linux]
references:
  - title: systemctl
    owner: systemd project (freedesktop.org)
    url: https://www.freedesktop.org/software/systemd/man/259/systemctl.html
  - title: journalctl
    owner: systemd project (freedesktop.org)
    url: https://www.freedesktop.org/software/systemd/man/latest/journalctl
  - title: ps(1)
    owner: Linux man-pages project (procps page)
    url: https://www.man7.org/linux/man-pages/man1/ps.1.html
  - title: signal(7)
    owner: Linux man-pages project
    url: https://www.man7.org/linux/man-pages/man7/signal.7.html
  - title: chmod(1)
    owner: Linux man-pages project (GNU coreutils page)
    url: https://man7.org/linux/man-pages/man1/chmod.1.html
---

# Users, processes and systemd services

## Users and groups

```sh
id                         # uid, gid and groups of the current user
getent passwd postgres     # one account: name:x:uid:gid:comment:home:shell
getent group docker        # members of a group
sudo -l                    # what you may run with sudo (asks for your password)
```

`getent` reads the system's account databases (local files or a directory service), so it is more reliable than reading `/etc/passwd` directly. A process runs with a user's identity, and file permissions are checked against it: a database server running as `postgres` can only read files that `postgres` may read.

**sudo** runs one command as another user (root by default). Prefix only the command that needs it, and read it before pressing Enter.

## Processes and signals

```sh
ps -ef | head                      # every process with its parent (PPID)
ps aux --sort=-%cpu | head -6      # top CPU users (GNU ps)
pgrep -a postgres                  # PIDs and command lines matching a name
```

To stop a process you send a **signal** with `kill`. `SIGTERM` (15, the default) asks it to exit cleanly; `SIGKILL` (9) ends it immediately with no clean-up; `SIGHUP` (1) makes many daemons reload their configuration. Stopping a database with SIGKILL can force crash recovery at the next start, so use it only when SIGTERM has failed.

::: macos
`ps aux` works on macOS too, but `--sort` is a GNU option. On a Mac use `ps aux -r` (sort by CPU) or `top -o cpu`.
:::

## systemd services

On most current distributions **systemd** starts and supervises services. Read-only first:

```sh
systemctl status nginx                          # state, PID, last log lines
systemctl list-units --type=service --state=running
systemctl is-enabled nginx                      # starts at boot?
journalctl -u nginx --since "15 min ago"        # this service's log
journalctl -u nginx -f                          # follow new lines (Ctrl-C to stop)
journalctl -p err -b                            # errors since this boot
```

State-changing (only on a system you are responsible for):

```sh
sudo systemctl restart nginx    # stop then start
sudo systemctl reload nginx     # re-read configuration, if the service supports it
sudo systemctl enable nginx     # start at boot (a configuration change)
```

After any change, verify with `systemctl status` and the journal.

::: macos
macOS has no systemd. Its equivalent is launchd: `launchctl list` to look, `brew services` for Homebrew services, and `log show` for logs.
:::

::: linux
Containers usually do not run systemd: the container's main process **is** the service, and its logs go to standard output (`docker logs`, `kubectl logs`).
:::

## Common mistakes

- `sudo systemctl restart` on a production service to "see if it helps": find the cause in the journal first.
- Reading `/var/log/<service>` when the service logs only to the journal.
- Running a whole shell as root (`sudo -i`) for one command.

## In RunShore

RunShore's databases run in pods, so inside them you use `ps` and the database's own tools rather than `systemctl`. On a Linux host running Docker, `systemctl status docker` and `journalctl -u docker` are the first checks when containers will not start.

## Quiz

### Which signal lets a process clean up before it exits?
- [x] SIGTERM
- [ ] SIGKILL
- [ ] None: all signals end it immediately
Explanation: SIGTERM can be handled by the program, which can then finish writing and close connections. SIGKILL cannot be caught or ignored.

### Which command shows the last 15 minutes of one service's log?
- [ ] `systemctl status nginx --since 15m`
- [x] `journalctl -u nginx --since "15 min ago"`
- [ ] `tail /var/log/systemd`
Explanation: `journalctl -u <unit>` filters the journal by unit, and `--since` limits the time window.

### Which of these changes the system?
- [ ] `systemctl is-enabled nginx`
- [ ] `journalctl -p err -b`
- [x] `systemctl enable nginx`
Explanation: `enable` makes the service start at boot. The other two only read state.

## Exercises

### E1. Investigate a service without changing it
Kind: read-only
On a Linux machine with systemd (a VM is ideal), pick one running service. Show how you would find its state, whether it starts at boot, its main PID and the errors it logged since boot.
Good answer: `systemctl status <svc>`, `systemctl is-enabled <svc>`, main PID from status or `systemctl show -p MainPID <svc>`, `journalctl -u <svc> -b -p err`; all read-only; no restart.

### E2. Plan a safe restart
Kind: state-changing
A colleague asks you to restart a web server after editing its configuration. Write the steps you would take, in order, including checks before and after.
Good answer: Validate the configuration first with the service's own test (e.g. `nginx -t`); prefer `reload` if supported; check `systemctl status` and the journal before; get agreement/maintenance window for production; run `sudo systemctl reload|restart`; verify status, journal and a real request afterwards; have a rollback (backup of the old config).
