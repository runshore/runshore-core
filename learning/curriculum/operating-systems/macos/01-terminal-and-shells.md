---
title: Terminal, iTerm2 and your shell
level: beginner
minutes: 20
summary: What a terminal and a shell are, which shell your Mac runs, and your first read-only commands.
objectives:
  - Tell the difference between a terminal app and a shell
  - Find out which shell you are using and where your login shell is set
  - Move around the filesystem and read a command's manual
prerequisites:
  - A Mac with an administrator or standard user account
environments: [macos, linux]
references:
  - title: Terminal User Guide
    owner: Apple
    url: https://support.apple.com/guide/terminal/welcome/mac
  - title: Use zsh as the default shell on your Mac
    owner: Apple
    url: https://support.apple.com/en-us/102360
  - title: iTerm2 documentation
    owner: iTerm2 project
    url: https://iterm2.com/documentation
  - title: The Z Shell Manual - Startup and shutdown files
    owner: Zsh project
    url: https://zsh.sourceforge.io/Doc/Release/Files.html
---

# Terminal, iTerm2 and your shell

## Key ideas

A **terminal** is the window you type into. On a Mac that is Apple's **Terminal** app (in Applications > Utilities) or a third-party app such as **iTerm2**. A **shell** is the program running inside that window: it reads what you type, runs commands, and prints their output. The terminal draws text; the shell does the work.

**Terms**
- **Shell**: a command interpreter, for example zsh or Bash.
- **zsh** (Z shell): the default shell for new user accounts on macOS since macOS Catalina.
- **Bash** (Bourne Again SHell): the GNU shell, the usual default on Linux.
- **Login shell**: the shell recorded for your account, started when you open a new terminal window.
- **Prompt**: the text the shell prints when it is ready, such as `you@mac ~ %` in zsh or `you@host:~$` in Bash.

## Which shell am I using?

Two different questions, two different commands:

```sh
echo "$SHELL"          # your login shell, from your account settings
ps -p $$ -o comm=      # the shell running in this window right now
```

- `$SHELL` is an environment variable set when you log in. It does not change if you start another shell by hand.
- `$$` is the process ID of the current shell; `ps -p <pid> -o comm=` prints that process's command name with no header.

::: macos
On a new Mac account both normally print zsh (`/bin/zsh` and `-zsh`; the leading `-` marks a login shell). Accounts created before macOS Catalina may still use `/bin/bash`; Apple's support article explains how to switch with `chsh -s /bin/zsh`. Changing your login shell is a configuration change: it takes effect in new windows, and you can switch back the same way.
:::

::: linux
Most Linux distributions use Bash as the default login shell, so you will usually see `/bin/bash` and `bash` (or `-bash`). The login shell is stored in `/etc/passwd`; read yours without changing anything with `getent passwd "$USER"` (the last field is the shell).
:::

## Moving around

```sh
pwd                 # print the current (working) directory
ls -la              # list everything here, including hidden files, in long form
cd ~/Documents      # change directory; ~ means your home directory
cd -                # go back to the previous directory
```

`ls -la` combines two flags: `-l` (long format: permissions, owner, size, date) and `-a` (all files, including names starting with a dot, such as `.zshrc`). These commands are **read-only**: they change nothing on disk.

## Reading the manual

Every standard command documents itself:

```sh
man ls              # the full manual page; press q to quit, / to search
command -v ls       # where the command comes from (a file, a builtin or an alias)
type cd             # how the shell will interpret a name
```

::: macos
macOS ships BSD versions of many tools (`ls`, `sed`, `date`, `stat`). Their manual pages are installed on your Mac, and `man <command>` is the authoritative reference for the version you have. Options sometimes differ from the GNU versions on Linux.
:::

::: linux
Linux distributions ship the GNU versions. Most also accept `--help` (for example `ls --help`), which BSD tools on macOS usually do not.
:::

## Terminal and iTerm2

Both apps run the same shell, so every command in this lesson works in either. iTerm2 adds features such as split panes and a searchable history of output; Apple's Terminal is built in and needs no installation. Choose either. The shell, not the terminal app, decides how commands behave.

## Common mistakes

- Assuming `$SHELL` shows the shell you are running now. It shows your login shell.
- Typing a command from a Linux tutorial on a Mac and getting `illegal option`: you are using the BSD version. Check `man <command>` on your Mac.
- Pasting commands that start with `$ ` or `% `: that is the prompt, not part of the command.

## In RunShore

Almost all of RunShore's scripts start with `#!/usr/bin/env bash` (look at the first line of `db-platform/sybase/deploy/kubernetes/deploy.sh`), so they run under Bash whatever your interactive shell is. You can type commands in zsh and still run RunShore's Bash scripts with `bash script.sh`.

## Quiz

### Which command prints the shell running in the current window?
- [ ] `echo $SHELL`
- [x] `ps -p $$ -o comm=`
- [ ] `ls -la`
Explanation: `$SHELL` is your login shell from your account settings. `$$` is the current shell's process ID, and `ps -p $$ -o comm=` prints that process's name.

### What does the `-a` in `ls -la` add?
- [ ] Sorting by age
- [x] Files whose names start with a dot
- [ ] Access permissions
Explanation: `-a` lists all entries, including hidden "dot files" such as `.zshrc`. Permissions come from `-l` (long format).

### You open Terminal on a Mac set up last year. Which shell is it most likely to be running?
- [x] zsh
- [ ] Bash
- [ ] sh
Explanation: zsh has been the default login shell for new accounts since macOS Catalina. Bash is the usual default on Linux.

## Exercises

### E1. Identify your shells
Kind: read-only
Run `echo "$SHELL"` and `ps -p $$ -o comm=` in a new terminal window. Paste both results, then start Bash by typing `bash`, run both commands again, and paste those results too. Explain why one value changed and the other did not.
Good answer: `$SHELL` stays the same (the login shell, e.g. /bin/zsh) because it is set at login and inherited; `ps -p $$` changes to bash because `$$` is now the new Bash process. Mentions that typing `exit` returns to the original shell. No configuration was changed.

### E2. Read a manual page
Kind: read-only
Open `man ls` and find the option that sorts by modification time. Write the option, then the full command you would use to list your home directory newest first, in long format.
Good answer: The option is `-t` (sort by time modified, newest first). A correct command is `ls -lt ~` (or `ls -lt "$HOME"`); `-r` would reverse to oldest first. Notes that this is read-only.
