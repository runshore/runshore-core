# Release and handover

What a release of `runshore-core` is today, how one is cut, what has and has not been proven, and what a new engineer or recruiter should read first.

Written 2026-12-26 from the repository at `3a45a085`. Facts come from files and git history. Anything not proven is labelled.

Status labels: COMPLETE (verified by evidence), IN PROGRESS, BLOCKED, NOT STARTED, NEEDS VERIFICATION, NOT RUN.

## 1. Current release state

| Item | Status | Evidence |
|---|---|---|
| Product version | `2.0.0-dev` | `VERSION` |
| A released version (git tag `vX.Y.Z`) | NOT STARTED | No `v*` tag exists in this repository |
| Release candidate notes | Out of date | `RELEASE-CANDIDATE-NOTES.md` still mentions SAP ASE media, which was removed from `main` |
| Changelog | Out of date | `docs/CHANGELOG.md` stops at 2026-11-25 ("Unreleased") |
| r5 release notes | Partly out of date | `docs/release-notes-r5.md` says there is no TEI button and that nothing is pushed. Both changed after 2026-12-19 |
| Continuous integration | NOT STARTED | No `.github/workflows` folder |
| Release tarball build and `test_release.sh` | Dry run passed 2026-12-26 (15 PASS, 0 FAIL, 3 WARN) | On a throwaway tag, not a release. See `VALIDATION_EVIDENCE.md` section 6 |
| `install_test.sh` | NOT RUN | Installs a packaged copy on a host |

Conclusion: `runshore-core` is a source repository that works from a clone. It is not a released product. No release should be cut until the NEEDS VERIFICATION items in section 5 are closed.

## 2. How a release is cut (as designed)

The tooling is in `scripts/release/`. It is written down here as designed; it was not run this week.

1. `release.sh patch|minor|major|X.Y.Z` checks the tree is clean, finds the latest `vX.Y.Z` tag, lists the commits since then, writes them to `docs/CHANGELOG.md`, commits "Release vX.Y.Z" and creates an annotated tag. It asks before writing.
2. `git push --follow-tags` publishes the commit and tag.
3. `package_release.sh [vX.Y.Z]` builds the tarball from exactly that tag with `git archive`. Secrets, `runtime/`, `logs/`, `node_modules/`, built binaries and personal files are excluded, and checks run before the tarball is accepted.
4. `install_test.sh [vX.Y.Z | --worktree]` installs the copy the way a new user would, checks it, then restores the host.
5. Other checks: `check_corpus_boundary.py` (Ask AI corpus boundary), `test_release.sh`, `test_knowledge_runtime.py`, `build_rag_index.sh` and `build_knowledge_bundle.py` for the Ask AI index.

Known mismatches to fix before the first release:

- `release.sh` says "there is no VERSION file", but `VERSION` exists and reads `2.0.0-dev`. Decide which is the source of truth.
- `release.sh` starts from the latest `v*` tag, and there is none. Its default start is 1.0.0, which is wrong for RunShore 2.
- The Ask AI index (`rag/index/knowledge-index.json`) was not regenerated, by instruction. The release build rejects a mismatched index, so this must be a separate, approved step.

Fixed after the 2026-12-26 dry run (see `VALIDATION_EVIDENCE.md` section 6): the package now leaves out the developer-only `tools/ui/payload` folder, its credential scan accepts the exact redaction-test fixtures in `ui/backend/ai/safety_test.go`, and `test_release.sh` compares non-ASCII file names correctly. Still open from that run: 12 files that name the Mac home folder, and two settings files that exist nowhere in the repository.

## 3. Install paths

| Host | Entry point | Proven this week |
|---|---|---|
| Native Linux | `scripts/install/install_prereqs_linux.sh`, `runshore_service_linux.sh` | Signature checks for the AWS CLI and MongoDB tools verified against real vendor packages on Lima. Full install on a clean Ubuntu 24.04 VM from a git clone verified 2026-12-26: `validate` PASS (`VALIDATION_EVIDENCE.md` section 7) |
| macOS with Lima | `scripts/install/install_prereqs_macos.sh`, `macos_lima.sh` | Lima is the working Linux test host (k3s). Mac prerequisite install NEEDS VERIFICATION |
| Windows with WSL2 | `scripts/install/windows/` and the Windows app (`RunShore-Setup.exe`, Inno Setup) | NOT RUN. PowerShell and the installer were not executed this week |

Customer-facing preparation is in `PRE_REQUISITES.md` (version 1.1, reviewed 10 December 2026). It describes a guest download of a release archive, which has no `.git` history, and a Git clone with Git-based updates.

Installer hardening done: SEC-001 to SEC-016 are in `SECURITY_REMEDIATION_REGISTER.md`. Open and low: SEC-007 (k3s install script) and SEC-009 (vendor apt keys).

## 4. Handover: what to read, in order

1. `README.md`, then `PROJECT_CHARTER.md` (scope, rules, status labels, document list).
2. `docs/engineering/PLATFORM_ARCHITECTURE.md` and `REPOSITORY_STRUCTURE.md`.
3. `docs/engineering/REFACTORING_PROGRESS.md` and `SOURCE_RECONCILIATION.md` (what changed and how the history was assembled).
4. `docs/engineering/SECURITY_REMEDIATION_REGISTER.md` and `VALIDATION_EVIDENCE.md` (what is fixed, what is proven, what is not).
5. `docs/engineering/DECISION_RECORD_SYBASE_SQLSERVER_OUT_OF_MAIN.md` (why Sybase, SQL Server and CloudWatch live on branches).
6. `docs/engineering/SCRIPT_INVENTORY.md` (where the scripts are, by folder).
7. Runbooks: `docs/runbooks/customer-site-runbook.md` and `disaster-recovery-runbook.md`.

### Repositories and hosts

- Authoritative repository: `runshore/runshore-core` on GitHub (private since 2026-12-26), branch `main`. Work is done on the Mac in `integration/platform-modernisation` and pushed by fast-forward only.
- Audit trail on `origin`: branches `feature/sybase`, `feature/sql-server-kubernetes` and tag `pre-sybase-cloudwatch-removal`. Do not delete them.
- Lima VM `runshore-linux2` is the clean test host: a git clone of `main` updated by fast-forward, installed from scratch on 2026-12-26 and healthy. The older VM `runshore-linux` is stopped, kept as a fallback and not deleted; its unique data is backed up on the Mac. The Windows laptop is a later test clone, not yet updated.
- Ownership: `CODEOWNERS` is `* @linussbap`. Commits use that identity. History was not rewritten.

### Working rules a new engineer must keep

- One change at a time. Back up, test, roll back on failure. No claim of completion without evidence.
- Container path is containerd, k3s or Podman, with an OCI archive imported into k3s containerd. Do not reintroduce Docker or Minikube as Linux dependencies.
- Changes apply to all three clouds and all databases together unless an exemption is written down.
- Never commit secrets or generated artefacts. Never delete `.runshore-backups/` without a decision.

## 5. Not done or not verified (the release blockers)

| Item | Status |
|---|---|
| First `vX.Y.Z` tag and release | NOT STARTED |
| `RELEASE-CANDIDATE-NOTES.md`, `docs/CHANGELOG.md`, `docs/release-notes-r5.md` brought up to date | NOT STARTED |
| `docs/runbooks/platform-rebuild-runbook.md` | Empty file (0 lines). Needs writing or removing |
| `docs/architecture/platform-architecture.md` | Empty file, linked from the README |
| `install_test.sh`, and a package built from a real release tag | NOT RUN |
| End-to-end install on a clean Linux host | COMPLETE from a git clone on Ubuntu 24.04 (2026-12-26, `validate` PASS). From a packaged tarball: NOT RUN |
| Windows installer and PowerShell scripts | NOT RUN |
| Real database login and workflows against deployed databases | PostgreSQL: COMPLETE (healthy 3-instance cluster, logins pass, backup and PITR assessment success). MySQL, MongoDB: NOT RUN |
| Cloud deployments (AWS, Azure, GCP) | NOT RUN (no cloud accounts used) |
| Full-history secret scan (gitleaks) | NOT STARTED. Needs approval to install. Do it before sharing the repository |
| shellcheck across scripts | NOT RUN |
| Ask AI index refresh and removal of stale indexed material | Held by instruction |
| Remaining engineering standards (governance, script standard, refactoring plan, validation standard, security standard, threat model) | NOT STARTED |
| Legacy and duplicate file removal | Needs approval item by item |
| SEC-007, SEC-009, SEC-010 to SEC-015 | Open, see the register |
| Security statement | Never claim the platform is vulnerability-free. Findings are tracked with severity and residual risk |

## 6. Suggested order to reach a first release

1. Secret scan of full history (needs approval).
2. Fix the `release.sh` and `VERSION` mismatch; decide the first tag.
3. Update the three release documents.
4. Run `install_test.sh` on the Mac (`package_release.sh` and `test_release.sh` passed as a dry run), then repeat the clean Linux install from the packaged tarball. The clean install from a git clone is done and recorded in `VALIDATION_EVIDENCE.md` section 7.
5. Update the Windows clone and run the Windows install on the laptop.
6. Only then cut the tag.
