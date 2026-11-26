---
title: Safe, idempotent scripts
level: intermediate
minutes: 40
summary: Scripts you can run twice - check before you change, back up and restore, clean up, and keep secrets off the command line.
objectives:
  - Make each step idempotent so a second run changes nothing
  - Back up before changing a file and restore it automatically when a step fails
  - Keep passwords out of command-line arguments and logs
prerequisites:
  - Bash scripting basics
environments: [macos, linux]
references:
  - title: Bash Reference Manual - Bourne Shell Builtins (trap)
    owner: GNU Project
    url: https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html
  - title: Bash Reference Manual - The Set Builtin
    owner: GNU Project
    url: https://www.gnu.org/software/bash/manual/html_node/The-Set-Builtin.html
  - title: GNU Coreutils manual (mkdir, mktemp, install)
    owner: GNU Project
    url: https://www.gnu.org/software/coreutils/manual/html_node/index.html
  - title: sed(1)
    owner: FreeBSD project (BSD sed, as on macOS)
    url: https://man.freebsd.org/sed(1)
    note: On your Mac, man sed shows the exact version installed.
  - title: GNU sed manual
    owner: GNU Project
    url: https://www.gnu.org/software/sed/manual/sed.html
---

# Safe, idempotent scripts

## Idempotent means "safe to run again"

An **idempotent** step leaves the system in the same state whether it runs once or ten times. That lets you re-run a script after a failure without making things worse.

```bash
mkdir -p "$HOME/.myapp"                         # no error if it already exists

line='export MYAPP_HOME="$HOME/.myapp"'
grep -qxF "$line" "$HOME/.zshrc" || echo "$line" >> "$HOME/.zshrc"   # add once

kubectl get namespace demo >/dev/null 2>&1 || kubectl create namespace demo
```

The pattern is **check, then change only if needed**. `grep -qxF` looks for the exact line (`-x` whole line, `-F` fixed string, `-q` quiet); `||` runs the second command only when the first fails.

## Back up, change, test, restore on failure

```bash
#!/usr/bin/env bash
set -euo pipefail
target="config/app.conf"
backup="$(mktemp "${TMPDIR:-/tmp}/app.conf.XXXXXX")"
cp -p "$target" "$backup"                       # -p keeps mode and timestamps

restore() { cp -p "$backup" "$target"; echo "restored $target" >&2; }
trap 'restore' ERR                              # any failing command -> restore

sed 's/^timeout=.*/timeout=30/' "$backup" > "$target"   # the change
grep -q '^timeout=30$' "$target"                        # the test (fails -> ERR)

trap - ERR                                      # success: keep the change
echo "updated $target (backup: $backup)"
```

- `mktemp` creates a unique temporary file safely.
- `trap '...' ERR` runs the handler when a command fails under `set -e`; `trap - ERR` removes it.
- Writing the new file from the backup with `sed ... > "$target"` avoids `sed -i`, whose options differ between systems (below).

::: macos
BSD `sed` on macOS needs an argument after `-i`: `sed -i '' 's/a/b/' file` (empty backup suffix). The GNU form `sed -i 's/a/b/' file` fails or misbehaves on a Mac.
:::

::: linux
GNU `sed` accepts `sed -i 's/a/b/' file`, and `sed -i.bak ...` to keep a backup. The BSD form with a separate `''` argument fails on Linux.
:::

## Show what you run

```bash
run() { printf '+ %s\n' "$*"; "$@"; }
run kubectl get pods -n demo
```

Printing each command before running it makes logs easy to follow. `set -x` does the same for every line, but it also prints variable values, including secrets.

## Keep secrets off the command line

Any user on the machine can see a running program's arguments with `ps`. A password given as a command-line argument (for example after `-p` or `--password`) is visible for as long as the command runs, and may be saved in shell history or logs.

```bash
# Instead of putting it in an argument, give it on standard input:
printf '%s\n' "$DB_PASS" | some_tool --password-stdin
# or in a private option file the tool documents (MySQL clients read one with
# --defaults-extra-file; create it with chmod 600 so only you can read it):
mysql --defaults-extra-file="$HOME/.my-admin.cnf" -u admin
```

Use the tool's documented way to read a credential: standard input or a file only you can read (`chmod 600`). Environment variables are better than arguments but can still leak to child processes and crash reports; some tools, such as MySQL clients, discourage them. Never `echo` a credential into a log.

## Common mistakes

- Appending to a file on every run (`echo ... >> file`) instead of checking first.
- Assuming `sed -i` works the same on macOS and Linux.
- Leaving temporary files behind: add `trap 'rm -f "$tmp"' EXIT`.
- `set -x` in a script that handles passwords.

## In RunShore

RunShore's Sybase scripts read the sa password from one place (`db-platform/sybase/common/ase_image_password.sh` and `ase_login.sh`) and pass it into the container on standard input, never as an argument on the host's command line. (Inside the container `isql` still receives it with `-P`, a known remaining item.) Several scripts also use the portable `sed_inplace` helper covered in "BSD versus GNU tools". Suggestion: apply the back-up, test and restore pattern above whenever you change RunShore's own files.

## Quiz

### Which line adds a setting to a file only once?
- [ ] `echo "$line" >> file`
- [x] `grep -qxF "$line" file || echo "$line" >> file`
- [ ] `echo "$line" > file`
Explanation: The `grep` checks for the exact line; `||` appends only when it is missing. The first appends every time; the last overwrites the whole file.

### Why is `mysql -p"$PASSWORD"` risky?
- [ ] mysql ignores passwords given this way
- [x] Other users can see the argument with `ps`
- [ ] It only works in zsh
Explanation: Command-line arguments are visible to other processes while the command runs, and may end up in history or logs.

### How do you edit a file in place with sed on macOS without a backup?
- [ ] `sed -i 's/a/b/' file`
- [x] `sed -i '' 's/a/b/' file`
- [ ] `sed --in-place file`
Explanation: BSD sed requires the backup-suffix argument after `-i`; an empty string means no backup. The first form is the GNU syntax.

## Exercises

### E1. Make a step idempotent
Kind: configuration
Write the Bash lines that ensure the directory `$HOME/runshore-notes` exists and contains a file `README.txt` with the line `Notes for RunShore`, without duplicating anything when run twice. Explain why it is idempotent.
Good answer: `mkdir -p "$HOME/runshore-notes"`; checks the line with `grep -qxF 'Notes for RunShore' "$f" 2>/dev/null || echo 'Notes for RunShore' >> "$f"` (or creates the file only if missing); quotes paths; explains that the second run finds everything present and changes nothing.

### E2. Spot the leak
Kind: read-only
A script contains `set -x` and `curl -u "admin:$API_TOKEN" https://example.com/api`. Explain the two ways the token can leak and how you would fix each.
Good answer: `set -x` prints the expanded command (token) to the log; the `-u` argument is visible in `ps` while curl runs. Fix: remove `set -x` (or disable it around the call with `set +x`), and pass credentials via a file/netrc/config read from stdin (e.g. `curl --config -` or `-K` with a 600 file, or a header from a file) instead of the argument; never echo the token.
