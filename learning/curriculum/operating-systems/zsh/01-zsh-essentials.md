---
title: zsh essentials
level: beginner
minutes: 25
summary: How zsh starts, where to put settings like PATH, and the differences from Bash that catch people out.
objectives:
  - Know which startup file zsh reads in which situation, and where each setting belongs
  - Add a directory to PATH safely and verify it
  - Recognise the zsh and Bash differences that break copied commands and scripts
prerequisites:
  - Terminal, iTerm2 and your shell
environments: [macos, linux]
references:
  - title: The Z Shell Manual - Startup/Shutdown Files
    owner: Zsh project
    url: https://zsh.sourceforge.io/Doc/Release/Files.html
  - title: The Z Shell Manual - table of contents
    owner: Zsh project
    url: https://zsh.sourceforge.io/Doc/Release/zsh_toc.html
  - title: Use zsh as the default shell on your Mac
    owner: Apple
    url: https://support.apple.com/en-us/102360
  - title: Homebrew Installation
    owner: Homebrew project
    url: https://docs.brew.sh/Installation
---

# zsh essentials

## Startup files

zsh reads up to four files from your home directory (and matching system files under `/etc`), in this order:

| File | Read by | Put here |
|---|---|---|
| `~/.zshenv` | every zsh, including scripts | almost nothing: it runs for every script |
| `~/.zprofile` | login shells | `PATH` and other environment set once per login |
| `~/.zshrc` | interactive shells | prompt, aliases, completion, key bindings |
| `~/.zlogin` | login shells, after `.zshrc` | rarely needed |

`~/.zlogout` runs when a login shell exits. The zsh manual's "Startup/Shutdown Files" section is the reference.

::: macos
Terminal and iTerm2 start each new window as a **login** shell, so both `~/.zprofile` and `~/.zshrc` are read. Homebrew's installer tells you to add `eval "$(/opt/homebrew/bin/brew shellenv)"` to `~/.zprofile`, which sets `PATH` and related variables.
:::

::: linux
Terminal apps on Linux usually start **non-login** interactive shells, so only `~/.zshrc` is read in a new window; `~/.zprofile` runs at login (for example over SSH). If zsh is not installed, it is usually available as the `zsh` package.
:::

## Adding to PATH

```zsh
echo $PATH | tr ':' '\n'          # one directory per line (read-only)
path=("$HOME/bin" $path)          # zsh: prepend to the path array
export PATH                       # make sure child processes see it
command -v mytool                 # verify which file a name resolves to
```

zsh keeps `PATH` and the array `path` in sync, so you can edit either. Put the line in `~/.zprofile`, open a new window, then verify. Prepending a directory means its tools win over system ones with the same name: do it deliberately.

## Differences from Bash that bite

| Behaviour | Bash | zsh |
|---|---|---|
| Unquoted `$var` with spaces | split into words | **not** split (one word) |
| Array index of first element | `${a[0]}` | `${a[1]}` (arrays start at 1) |
| Glob with no match, e.g. `ls *.bak` | passes `*.bak` literally | error: `no matches found` |
| `echo -e` | needed for escapes | escapes interpreted by default |

These are why copied commands sometimes behave differently, and why scripts should name their shell. A script with `#!/usr/bin/env bash` runs in Bash even when you start it from zsh; running `zsh script.sh` or `source script.sh` would use zsh rules instead.

## Options

```zsh
setopt                     # options currently on (read-only)
setopt AUTO_CD             # type a directory name to cd into it
unsetopt NOMATCH           # make unmatched globs behave like Bash (use with care)
```

Changing options in `~/.zshrc` is a configuration change for every new shell; try it in one window first.

## Common mistakes

- Putting `PATH` changes in `~/.zshrc` and also in `~/.zprofile`, so directories appear twice.
- Heavy commands in `~/.zshenv`, which slow down every script that starts zsh.
- Running a Bash script with `source` from zsh.

## In RunShore

You can use zsh for your own typing and still run RunShore's Bash scripts unchanged with `bash <script>`: the shebang decides. The RunShore run commands such as `bash "$(ls -t ~/Downloads/<name>*.sh | head -1)"` work the same in zsh and Bash.

## Quiz

### You want a directory added to PATH once per login on a Mac. Which file?
- [ ] `~/.zshenv`
- [x] `~/.zprofile`
- [ ] `~/.zlogout`
Explanation: `~/.zprofile` is read by login shells, which is how Terminal and iTerm2 start on macOS. `~/.zshenv` runs for every zsh, including scripts.

### In zsh, `a=(one two three); echo ${a[1]}` prints...
- [x] one
- [ ] two
- [ ] nothing
Explanation: zsh arrays start at index 1 by default; in Bash `${a[1]}` would be "two".

### Why does `ls *.bak` print "no matches found" in zsh?
- [ ] The file is hidden
- [x] zsh reports a glob pattern that matches nothing
- [ ] `ls` is not installed
Explanation: With the default NOMATCH option, zsh treats an unmatched glob as an error instead of passing the pattern to the command as Bash does.

## Exercises

### E1. Trace your startup files
Kind: read-only
List which of `~/.zshenv`, `~/.zprofile`, `~/.zshrc` and `~/.zlogin` exist on your machine and summarise what each sets (do not paste secrets). Say which ones a new terminal window reads.
Good answer: Uses `ls -la ~/.z*` and reads them; correctly explains order (zshenv, zprofile, zshrc, zlogin) and that a new macOS Terminal/iTerm2 window is a login shell (all four read), while on Linux usually non-login (zshenv and zshrc); masks any secrets.

### E2. Predict the output
Kind: read-only
For `f="a b"; for w in $f; do echo "[$w]"; done`, predict the output in Bash and in zsh, then check both. Explain the difference.
Good answer: Bash prints [a] then [b] (word splitting of unquoted $f); zsh prints [a b] once (no splitting by default, SH_WORD_SPLIT off). Notes quoting "$f" gives one word in both and is the portable choice.
