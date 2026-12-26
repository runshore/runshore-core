# Source reconciliation

How `runshore-core` was brought together from several working copies, what was merged, and what is still unverified.

Written 2026-12-26 from `git log` of this repository (201 commits at `59184a2b`). Where a fact is not visible in git history, it is marked NEEDS VERIFICATION instead of being filled in.

Status labels: COMPLETE (verified by evidence), IN PROGRESS, BLOCKED, NOT STARTED, NEEDS VERIFICATION, NOT RUN.

## 1. Summary

| Item | Status | Evidence |
|---|---|---|
| `runshore-core` is the single authoritative repository | COMPLETE | Branch `main` on `origin`; the Windows app installs from `runshore/runshore-core` `main` (`b9668b71`) |
| Mac, Lima and Windows work merged into one history | COMPLETE | Merge commits `3d416a68`, `aa28177b`, `ef83a424`, `6f28b327`, `708c8132` |
| r5 merge dropped some r4 and security work | COMPLETE (found and restored) | `aebd42d8` |
| File-by-file comparison of every source against `runshore-core` | NEEDS VERIFICATION | The comparison output is not stored in this repository |
| Original development repository left untouched | COMPLETE (by instruction) | `~/runshore-v2-containerd` at `8014be33` was only read |
| Windows laptop clone matches `main` | NOT RUN | The Windows laptop is a later test clone |

## 2. Sources

| Source | Where | Role | Rule |
|---|---|---|---|
| `runshore-core` | Mac `~/runshore-core`, GitHub `runshore/runshore-core` | The authoritative repository | Primary. All new work goes here |
| Original development repository | Mac `~/runshore-v2-containerd`, HEAD `8014be33`, branch `feature/sql-server-kubernetes` | The older working repository | Read only. Never modified |
| Mac merge copy | Mac | Recovery point | Not a working copy |
| Lima VM `runshore-linux` | `~/runshore-core` on the VM | Linux test clone | Updated by fast-forward only |
| Windows laptop | WSL distro `RunShore-Ubuntu-24.04` | Later test clone | Not yet updated from `main` |

## 3. How the history was assembled

The history in `runshore-core` starts at `215d4e92` (2026-11-26, "start of RunShore 2", copied from RunShore 1 at `e9e7e81`). It then carries the work of several lines, joined by merge commits:

| Step | Commit | What it joined |
|---|---|---|
| 1 | `3d416a68` | Mac RAG work (M1 and M2) and the cloud-tools commit into the containerd clean-up chain |
| 2 | `aa28177b` | Lima workload, registration and tooling commits (Podman workload images, Barman plugin, New Relic network check) into the Mac chain |
| 3 | `ef83a424` | Lima implementation changes |
| 4 | `ec694a5b` | The Lima development line (`work/containerd-runtime` at `26684b5`, with the customer-support toolkit) placed on the r4 package, so r5 could be three-way merged. Its tree is identical to the Lima head |
| 5 | `6f28b327` | The r5 knowledge-boundary work (RAG, TEI control, lint clean-up) merged into the Lima line |
| 6 | `aebd42d8` | Repair: restored r4 and security work that the r5 merge dropped (liveness checks for all databases, shared and platform library hardening, mocked test suites, evidence lifecycle; three-way merge for `troubleshooting.md` and `uninstall_prereqs_linux.sh`) |
| 7 | `708c8132` | Installer download verification (B1a) merged into the integration branch |

Other reconciliation work in the same period:

- `a3df36af`, `9e51a2ca`: three stale tests fixed and the knowledge-runtime test fixtures updated to the shipped content. No product code changed in the first.
- `51315a5d`, `54bd3c21`, `4e40f859`: Ask AI corpus boundary check, the VM address replaced by a placeholder, and a false claim removed from `CLIENT_SETUP.md`.
- `b9668b71`, `06589add`, `9b393aba`: the Windows app and installer now take their code from `runshore/runshore-core`, branch `main`.

### Authors in history

The history carries commits under four author identities, because the work was done on different machines at different times: 132, 50, 12 and 7 commits (201 in total). `.mailmap` maps them to one name in `git log` output. History was not rewritten, and a rewrite is not approved.

## 4. Lessons recorded

1. **A merge can silently drop work.** The r5 merge lost r4 and security changes. It was found and fixed in `aebd42d8`. Every future merge needs a check that nothing from the other side disappeared, not only that the build passes.
2. **A clean Git tree is not evidence of working code.** Tests and real-environment runs are recorded separately in `VALIDATION_EVIDENCE.md`.
3. **Originals stay read only.** The original development repository and the macOS, Lima and Windows originals were never edited during reconciliation.

## 5. Not done or not verified

| Item | Status |
|---|---|
| A stored file-by-file comparison of each source against `runshore-core` | NEEDS VERIFICATION. Rebuild it read only if an audit asks for it |
| Windows laptop clone brought to `main` and tested | NOT RUN |
| Lima clone one docs-only commit behind `main` after the 2026-12-26 push | Run `bash ~/runshore-core-lima-update.sh` on Lima |
| SQL Server source bundle built from the old repository on 2026-12-26 (460 files, 1 skipped) | NEEDS VERIFICATION. Not inspected for secrets; its use is undecided |
| Leftovers on the Mac: a worktree, a backup copy, one local branch, local `pre-*` undo tags | Keep-or-archive decision open |
| `.runshore-backups/` (24 files) | Keep-or-archive decision open. Not deleted |
| Duplicate `(1)` and `(2)` files in `ai/` | Removal needs approval item by item |

## 6. Related documents

- `PROJECT_CHARTER.md`
- `docs/engineering/REFACTORING_PROGRESS.md` (the week, day by day, and the Sybase, SQL Server and CloudWatch removal)
- `docs/engineering/VALIDATION_EVIDENCE.md`
- `docs/engineering/SECURITY_REMEDIATION_REGISTER.md`
- `docs/engineering/DECISION_RECORD_SYBASE_SQLSERVER_OUT_OF_MAIN.md`
