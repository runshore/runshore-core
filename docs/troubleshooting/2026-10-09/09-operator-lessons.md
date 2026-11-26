---
title: Operator lessons — running change scripts safely
date: 2026-10-09
area: How to run platform scripts
---

# Operator lessons: running change scripts safely

## 1. Pasting several commands at once answers the COMMIT prompt for you
**Symptom:** a script showed `COMMIT these changes? (y/N)` then `Not committed.` without the user typing anything.
**Cause:** several commands were pasted together. The prompt read the *next pasted line* (e.g. `bash "$(ls -t ...)"`) as the answer.
A stray `y` was also appended to the next command (`check_validate_all_clouds.shy: No such file`).
**Rule:** paste only the commands up to a script that asks a question; answer it; then paste the next ones.
Scripts now print `(Type y and Enter. Do not paste other commands while this waits.)`.
**Recovery:** re-run the same script — it reports `ALREADY` for every applied change and asks COMMIT again — or use a no-question commit script
(`commit_validate_changes.sh` commits only the named files that are still uncommitted).

## 2. A safety stop is success, not failure
`[FAIL] ... -- nothing changed` from a pre-check means the script protected the repo. Examples today:
- `other code reads 'Status:   running'` → matched a compiled binary; check narrowed to source files.
- `these scripts call the local validate scripts` → revealed build scripts that need the real check; led to strict mode.
Read the reason, report it, and adjust the script — never bypass.

## 3. Idempotency
Every change script can be run again safely: `OK` = changed now, `ALREADY` = was already applied, `NOMATCH` = expected code not found → stop, nothing changed.

## 4. Where things are
- Backups of every changed file: `~/.dbplat-backups/<script>-<timestamp>/`
- Read-only reports: `~/Downloads/<name>_<timestamp>.txt` (drag into chat; they contain no secret values)
- Restart after backend (Go) changes: `nohup bash scripts/runtime/manage-stack.sh full`, wait ~30 s. Script-only changes need no restart.

## 5. Standard run command
```
cd <repo>
bash "$(ls -t ~/Downloads/<script-name>*.sh | head -1)"
```
`ls -t ... | head -1` picks the newest download, so re-downloaded versions (`name (1).sh`) are used automatically.
