---
title: Bash scripting basics
level: beginner
minutes: 35
summary: Write a small, correct Bash script - shebang, strict mode, quoting, variables, conditions and exit status.
objectives:
  - Start a script with the right shebang and strict-mode options, and know their limits
  - Quote variables correctly and give them defaults
  - Use conditions, loops, functions and exit status to control a script
prerequisites:
  - Terminal, iTerm2 and your shell
environments: [macos, linux]
references:
  - title: Bash Reference Manual - The Set Builtin
    owner: GNU Project
    url: https://www.gnu.org/software/bash/manual/html_node/The-Set-Builtin.html
  - title: Bash Reference Manual - Shell Parameter Expansion
    owner: GNU Project
    url: https://www.gnu.org/software/bash/manual/html_node/Shell-Parameter-Expansion.html
  - title: Bash Reference Manual - Conditional Constructs
    owner: GNU Project
    url: https://www.gnu.org/software/bash/manual/html_node/Conditional-Constructs.html
  - title: Bash Reference Manual - Bash Conditional Expressions
    owner: GNU Project
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Conditional-Expressions.html
---

# Bash scripting basics

## A first script

```bash
#!/usr/bin/env bash
# check_port.sh - report whether a TCP port is free. Read-only.
set -euo pipefail

port="${1:-8080}"          # first argument, or 8080 if none was given

if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "Port $port is in use"
  exit 1
fi
echo "Port $port is free"
```

Line by line:
- `#!/usr/bin/env bash` (the **shebang**) runs the script with the first `bash` on your `PATH`.
- `set -euo pipefail` turns on **strict mode**: `-e` exits when a command fails, `-u` treats unset variables as errors, `-o pipefail` makes a pipeline fail if any command in it fails, not just the last.
- `"${1:-8080}"` is **parameter expansion** with a default: the first argument, or `8080`.
- `if command; then` tests the command's **exit status**: 0 means success, anything else means failure.
- `>/dev/null 2>&1` discards normal output and errors; only the exit status matters here.
- `exit 1` reports failure to whoever ran the script.

Run it with `bash check_port.sh 5173`, or make it executable (`chmod u+x check_port.sh`) and run `./check_port.sh 5173`. Check syntax without running anything: `bash -n check_port.sh`.

::: linux
On Linux replace the `lsof` line with `ss -ltn "sport = :$port" | grep -q LISTEN` if `lsof` is not installed; `ss` is part of iproute2.
:::

## Strict mode has limits

`set -e` does not stop a script in every case. It is ignored inside an `if` condition, in commands joined with `&&` or `||` (except the last), and in some command substitutions. Check important commands explicitly:

```bash
if ! cp "$src" "$dst"; then
  echo "copy failed: $src -> $dst" >&2
  exit 1
fi
```

`>&2` sends the message to standard error, where error messages belong.

## Quote your variables

```bash
file="My Report.txt"
rm $file       # WRONG: Bash splits it into two words, "My" and "Report.txt"
rm "$file"     # right: one argument
```

Without quotes Bash splits a variable's value on spaces and expands `*` and `?` as filename patterns. Quote every expansion unless you deliberately want splitting.

## Conditions and loops

```bash
if [[ -f "$config" && -r "$config" ]]; then echo "readable file"; fi
if [[ "$env" == "prod" ]]; then echo "careful"; fi
if (( count > 10 )); then echo "more than ten"; fi

for db in mysql postgres mongodb sybase; do
  echo "checking $db"
done
```

`[[ ... ]]` is Bash's conditional expression (`-f` file exists, `-r` readable, `-d` directory, `-z` empty string); `(( ... ))` does integer arithmetic.

## Functions

```bash
log() { printf '%s %s\n' "$(date '+%H:%M:%S')" "$*"; }
log "starting"
```

`$*` joins all arguments; `printf` is more predictable than `echo` for formatted output.

::: macos
macOS ships an old Bash (3.2) at `/bin/bash`. Features such as associative arrays (`declare -A`) and `mapfile` need Bash 4 or later: install a current Bash with Homebrew, keep the `#!/usr/bin/env bash` shebang, and check with `bash --version`.
:::

::: linux
Linux distributions ship a current Bash (5.x) at `/bin/bash` or `/usr/bin/bash`.
:::

## Common mistakes

- Unquoted variables, especially file names and paths.
- Assuming `set -e` catches every failure.
- Using Bash 4+ features in a script that will run with macOS's Bash 3.2.
- Writing `sh script.sh` for a Bash script: `sh` may be a different, simpler shell.

## In RunShore

RunShore's scripts use these patterns throughout: an `#!/usr/bin/env bash` shebang, `set -euo pipefail` (or `set -Eeuo pipefail`, where `-E` makes `ERR` traps apply inside functions too), quoted variables and defaults such as `"${NEWRELIC_NAMESPACE:-newrelic}"`. Open `observability/newrelic/registration/kubernetes/mysql/validate.sh` to see them in a real read-only check.

## Quiz

### What does `"${1:-8080}"` produce when the script is run with no arguments?
- [x] `8080`
- [ ] An empty string
- [ ] An "unbound variable" error
Explanation: `${parameter:-word}` uses `word` when the parameter is unset or empty, even under `set -u`.

### Why is `rm $file` dangerous when `file="My Report.txt"`?
- [ ] `rm` cannot delete files with spaces
- [x] Bash splits the value into two arguments
- [ ] The variable is not exported
Explanation: An unquoted expansion is split on whitespace and glob-expanded. `rm "$file"` passes one argument.

### Which statement about `set -e` is true?
- [ ] It catches every failing command
- [x] It is ignored for commands tested by `if`
- [ ] It only works on Linux
Explanation: Commands in an `if` condition, and all but the last command of an `&&`/`||` list, do not trigger `set -e`.

## Exercises

### E1. Make a script safe
Kind: read-only
Rewrite this script so that it is safe, and explain each change: `#!/bin/sh` / `dir=$1` / `cd $dir` / `ls -la`.
Good answer: Uses `#!/usr/bin/env bash` and `set -euo pipefail`; quotes "$1"/"$dir"; checks an argument was given (`${1:?usage: ...}` or an if with exit 1); checks the directory exists (`[[ -d "$dir" ]]`) and handles `cd` failure; explains each; script remains read-only.

### E2. Explain a pipeline failure
Kind: read-only
Explain why `grep error app.log | wc -l` exits 0 even when `app.log` does not exist, and what changes with `set -o pipefail`.
Good answer: Without pipefail the pipeline's status is the last command's (`wc -l` succeeds, printing 0); grep's failure (exit 2 for a missing file) is lost. With pipefail the pipeline returns the last non-zero status, so the script sees the failure (and `set -e` would stop). Mentions grep exits 1 for "no match", which pipefail also reports.
