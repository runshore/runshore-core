---
title: Files, permissions and processes on macOS
level: beginner
minutes: 30
summary: Read permission strings, change them safely, and find and stop processes, including the one using a port.
objectives:
  - Read a long-format permission string and explain who can do what
  - Change permissions with chmod in both symbolic and numeric form
  - Find a process, and the process listening on a port, before deciding whether to stop it
prerequisites:
  - Terminal, iTerm2 and your shell
environments: [macos, linux]
references:
  - title: Terminal User Guide
    owner: Apple
    url: https://support.apple.com/guide/terminal/welcome/mac
  - title: chmod(1)
    owner: Linux man-pages project (GNU coreutils page)
    url: https://man7.org/linux/man-pages/man1/chmod.1.html
  - title: signal(7)
    owner: Linux man-pages project
    url: https://www.man7.org/linux/man-pages/man7/signal.7.html
  - title: kill(1)
    owner: Linux man-pages project
    url: https://man7.org/linux/man-pages/man1/kill.1.html
---

# Files, permissions and processes on macOS

## Where things live

| Path | What it holds |
|---|---|
| `/Users/<you>` (`~`) | Your home folder |
| `/Applications` | Apps for all users |
| `/Library`, `~/Library` | Settings and support files (system-wide, per user) |
| `/usr/bin`, `/bin` | Tools shipped by Apple (protected by System Integrity Protection) |
| `/opt/homebrew` or `/usr/local` | Homebrew (Apple silicon or Intel) |

## Reading permissions

```sh
ls -l ~/.zshrc
# -rw-r--r--  1 you  staff  512 Nov 12 09:00 /Users/you/.zshrc
```

The first column has ten characters: the file type (`-` file, `d` directory, `l` symbolic link), then three groups of `r` (read), `w` (write) and `x` (execute) for the **owner**, the **group** and **others**. Here the owner can read and write; the group `staff` and everyone else can only read.

::: macos
A trailing `@` (for example `-rw-r--r--@`) means the file has **extended attributes**, such as `com.apple.quarantine` on downloaded files. List them with `xattr -l <file>` (read-only). A trailing `+` means an access control list; see it with `ls -le`.
:::

::: linux
A trailing `.` or `+` on Linux marks an SELinux context or an access control list. Extended attributes are listed with `getfattr -d <file>` when the attr tools are installed.
:::

## Changing permissions (configuration change)

```sh
chmod u+x deploy.sh        # symbolic: add execute for the owner (u)
chmod 750 deploy.sh        # numeric: owner rwx (7), group r-x (5), others none (0)
ls -l deploy.sh            # verify: -rwxr-x---
```

Each digit is a sum: read 4 + write 2 + execute 1. `chmod` only changes the mode bits; it is reversible, but a wrong mode on a key or a script can break things or expose data, so verify afterwards. Changing the **owner** (`chown`) needs administrator rights (`sudo`) and is a bigger change: avoid it on files you do not understand.

## Processes

```sh
ps aux | head -5                 # every process: user, PID, %CPU, %MEM, command
ps -ef | grep '[n]ginx'          # find one by name (the [n] stops grep matching itself)
top -o cpu                       # live view sorted by CPU (q to quit)
```

::: macos
`top -o cpu` sorts by CPU on macOS. Activity Monitor shows the same information graphically.
:::

::: linux
On Linux, `top` sorts by CPU by default; press `M` to sort by memory. `ps aux --sort=-%cpu | head` is a quick, scriptable alternative (GNU `ps` only).
:::

## Who is using that port?

Before starting a service you may need to know what already listens on its port:

::: macos
```sh
lsof -nP -iTCP:8000 -sTCP:LISTEN
```
`-n` and `-P` skip name and port lookups (faster, exact numbers); `-iTCP:8000` selects TCP port 8000; `-sTCP:LISTEN` keeps only listening sockets. Processes owned by other users appear only with `sudo`.
:::

::: linux
```sh
ss -ltnp 'sport = :8000'
```
`-l` listening, `-t` TCP, `-n` numeric, `-p` show the process (needs `sudo` for other users' processes).
:::

## Stopping a process (state-changing)

```sh
kill 12345          # send SIGTERM: ask the process to exit cleanly
kill -9 12345       # send SIGKILL: stop immediately, no clean-up
```

`kill` sends a **signal**. SIGTERM (the default) lets the program finish writing files and close connections. SIGKILL cannot be caught: use it only when SIGTERM fails, because the process gets no chance to clean up (a database killed this way may need recovery). Always confirm the PID first; stopping the wrong process can take down a service someone else depends on.

## Common mistakes

- `chmod 777` to "fix" a permission error: it gives everyone write access. Find the real cause instead.
- Killing by name with `killall` or `pkill` and matching more processes than intended.
- Forgetting that `sudo` commands run as root: read them twice.

## In RunShore

RunShore's local UI runs on ports such as 5173 (frontend) and 8080 (backend). When a start-up step reports a port in use, the read-only check above tells you which program holds it, so you can decide whether it is safe to stop. Never stop a service you did not start.

## Quiz

### What does the mode 640 give the group?
- [ ] Read and write
- [x] Read only
- [ ] No access
Explanation: 6 = read + write for the owner, 4 = read for the group, 0 = nothing for others.

### Which signal should you try first to stop a process?
- [x] SIGTERM (`kill <pid>`)
- [ ] SIGKILL (`kill -9 <pid>`)
- [ ] SIGSTOP
Explanation: SIGTERM asks the program to exit and lets it clean up. SIGKILL is the last resort because the process cannot react to it.

### On a Mac, which command shows what is listening on TCP port 8000?
- [ ] `ss -ltnp 'sport = :8000'`
- [x] `lsof -nP -iTCP:8000 -sTCP:LISTEN`
- [ ] `ps aux 8000`
Explanation: `ss` is a Linux (iproute2) tool and is not on macOS. `lsof` is available on both, and these options select listening TCP sockets on port 8000.

## Exercises

### E1. Explain a permission string
Kind: read-only
Run `ls -l` on any file in your home folder and paste one line. Explain each part of the permission string, then give the numeric (octal) form of that mode.
Good answer: Correctly identifies the type character, the owner/group/other triplets and what r, w, x allow; converts to octal correctly (e.g. -rw-r--r-- = 644); mentions @ or + if present (extended attributes / ACL on macOS).

### E2. Find what holds a port
Kind: read-only
Pick a port your Mac is using (for example 5173 or 8080 while RunShore is running). Show the command you used to find the listening process, its output, and what you would check before deciding whether it is safe to stop it.
Good answer: Uses `lsof -nP -iTCP:<port> -sTCP:LISTEN` (macOS) or `ss -ltnp` (Linux); identifies the PID and command; says to confirm which application it is and who started it, to try SIGTERM before SIGKILL, and not to stop services they did not start. Does not actually kill anything.
