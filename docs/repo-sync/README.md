# RunShore 2 repo sync

`tools/repo-sync.sh` keeps RunShore 2 the same on the three machines. **Run it on the Mac.**

```bash
bash ~/runshore-v2/tools/repo-sync.sh
```

## Model

| | Where | Role |
|---|---|---|
| Hub | GitHub `runshore/runshore-v2` (private), branch `main` | the one shared copy |
| Mac | `~/runshore-v2` | every change is made here first; commits and pushes `main` |
| Linux | Lima VM `runshore-linux`, `~/runshore-v2` | pulls `main` (fast-forward only), never commits |
| Windows | laptop `runshore-laptop`, WSL `RunShore-Ubuntu-24.04`, `~/runshore-v2` | pulls `main` (fast-forward only), never commits |

One branch only. RunShore 1 (the Platform) has its own repository, folders and repo-sync; this tool never touches them, and refuses to run in a repository that is not RunShore 2.

## What one run does

1. **Checks:** this is RunShore 2 (`VERSION` 2.x); the Lima VM and the laptop can be reached.
2. **Mac:** must be on `main`. The **secrets guard** stops everything if a credential-type file is tracked or about to be (`.env`, `wp-config.php`, private keys, `.tfvars`, kubeconfig, `machines.env`). Uncommitted work is listed and committed only after you type `y`. Then `main` is pushed.
3. **Linux, then Windows:** in each copy, `git fetch`, then fast-forward to `origin/main`. Local edits identical to GitHub are saved under `logs/repo-sync/dropped-<time>/` and dropped; any other local change stops that machine and leaves it as it was.

Nothing is rebuilt or restarted yet: RunShore 1 is what runs on Linux and Windows. A rebuild step is added when RunShore 2 starts running there.

It never force-pushes, never merges, never switches branches. Re-running is always safe.

## Machine values

Users, paths and addresses are not written into the scripts. They live in `local/machines.env` on the Mac (git-ignored, never committed):

```bash
export RS_LINUX_USER=<mac-user>          # Lima VM user
export RS_LINUX_REPO=/home/<mac-user>.linux/runshore-v2
export RS_WIN_USER=<win-user>            # WSL user
export RS_WIN_REPO=/home/<win-user>/runshore-v2
export RS_LAN_IP=<laptop-ip>
export RS_REPO_SLUG=runshore/runshore-v2
```

## GitHub access

- **Mac:** your normal GitHub login (SSH), remote `git@github.com:runshore/runshore-v2.git`.
- **Linux VM and laptop:** each has its own deploy key with write access to this repository only (`~/.ssh/runshore_v2_ed25519`), used through the ssh name `github-runshore-v2` in `~/.ssh/config`. Remote: `git@github-runshore-v2:runshore/runshore-v2.git`. Set up once by `runshore-v2-machines.sh`. RunShore 1's key and its `Host github.com` entry are separate and unchanged.
- The `runshore` organisation must allow deploy keys (Settings, Actions, General, Deploy keys). New organisations have it off by default.

## Output

`logs/repo-sync/repo-sync-<time>.log` in the Mac repo (git-ignored), also copied to the clipboard. The summary at the end shows one line per machine: `OK <before>-><after>`, `FAIL <reason>` or `skipped`.

## When it stops

| Message | Meaning | What to do |
|---|---|---|
| `STOPPED by secrets guard` | a credential-type file is tracked or would be | add it to `.gitignore`, `git rm --cached <file>` |
| `STOPPED (not RunShore 2)` | run in the wrong repository | use RunShore 1's own repo-sync there |
| `STOPPED (branch ...)` | the Mac is not on `main` | `git checkout main` |
| `FAIL local changes` | a Linux or Windows copy has edits that are not on GitHub | make the change on the Mac; then `git checkout -- <file>` on that machine |
| `FAIL push` | GitHub has a newer `main` | `git pull --ff-only` on the Mac, check, run again |
| `git fetch origin failed` | deploy key or organisation setting | check the deploy keys on `runshore/runshore-v2` and the organisation's deploy key setting |
