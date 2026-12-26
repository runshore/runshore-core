# Refactoring progress

What was done to `runshore-core` from 19 to 26 December 2026, in order, with the evidence for each item. Written
2026-12-26 at commit `758eaefc`. Status labels: COMPLETE (verified by evidence), IN PROGRESS, BLOCKED, NOT STARTED,
NEEDS VERIFICATION, NOT RUN (a check exists but was not run). Commit ids are short hashes on `main`. The list is
built from the commit history and the other documents in this folder; it does not claim more than they show.

## 1. Summary

| Area | Status |
|---|---|
| Single authoritative repository (`runshore-core`), Lima and Mac running from it | COMPLETE |
| RAG and knowledge-boundary work (r5) merged | COMPLETE (merged; see section 3) |
| Sybase, SQL Server and CloudWatch removed from `main` | COMPLETE (verified by evidence, see section 4) |
| Installer download verification (Go, Node, kubectl, Helm, AWS CLI, MongoDB tools) | COMPLETE for code; real installs on a clean host NEEDS VERIFICATION |
| Security register (16 findings) | Written; 4 fixed in code (SEC-001, 002, 008, 016), others open |
| Project identity (`linussbap`) | COMPLETE for new commits; pushed history not rewritten |
| Verification runs (Mac and Lima) | 41 and 42 passes, 0 failures, 2 NOT RUN each |
| Remaining engineering documents | 8 NOT STARTED (see `PROJECT_CHARTER.md`) |

## 2. Timeline

| Date | Work | Evidence |
|---|---|---|
| 19 Dec | r5 baseline received (checksum verified). Phases 1 to 8: knowledge corpus boundary, evaluation follows the shipped corpus, release builds and verifies its own vector index, embedding service circuit breaker and 3 s timeout, structured citations, weak-evidence rule, safety tests (a fix: bearer tokens were left in clear), `tei_control.sh` local-cluster-only with Lima mode | `b3a71a0b` to `33c39816` |
| 20 Dec | RAG decision recorded as an accepted ADR (hybrid, keyword fallback, pinned model). AI Search on/off control. Frontend lint clean-up in small commits (phases 14c to 14i). Customer-support diagnostics toolkit added | `80ad2f45` to `26684b5a` |
| 21 Dec | r5 work merged into the Lima dev line, which carries the customer-support toolkit | `6f28b327`, `dd7d9a1d` |
| 22 Dec | Corpus review and release check for the Ask AI boundary. r4 and security work that the r5 merge dropped was restored. Windows app (`RunShore-Setup.exe`) and installer from `runshore/runshore-core` | `51315a5d` to `9b393aba` |
| 23 Dec | Three stale tests fixed (no product code changed). Installer verifies Go, Node, kubectl and k3s downloads (B1a). **CloudWatch removed.** **Sybase removed in phase 2, steps 1 to 4b** | `a3df36af`, `bf8b2569`, `dcef839a`, `9516a8f0` to `aa4bf24f` |
| 24 Dec | Sybase removal finished (steps 4b to 5). Decision record written. `CODEOWNERS`, `.mailmap`, author line. Small fixes: unclosed command group in `check_cli.sh`, invalid YAML in `assessment.yaml`, literal password in `validate_connectivity.sh` replaced by an environment variable, 4 stale tests retired, pinned and hash-checked Helm install. `PROJECT_CHARTER.md` and `REPOSITORY_STRUCTURE.md` written | `96b85e6c` to `b57b0c7e` |
| 25 Dec | Test made fast under pyenv. Security register written. `manage-stack.sh stop` and `reset` also stop a leftover TEI port-forward (6 checks). Lima moved to a fresh clone of `runshore-core`; old stack stopped; boot service repointed and verified after a VM restart. `VALIDATION_EVIDENCE.md` written. AWS CLI install verified by signature (SEC-008) and the real package checked on Lima. Identity changed to `linussbap` | `cf24c74d` to `7643ab90` |
| 26 Dec | MongoDB tools install verified by signature (SEC-016) and the real package checked on Lima. Repository made private by the owner. Quick history scan for secret formats found none. These three engineering documents written | `58985ffc`, `758eaefc` |

## 3. The RAG and r5 work

Phases 1 to 14 of r5 are merged: the knowledge corpus boundary, release-built and verified vector index, retrieval
that falls back to keywords, an embedding service that cannot hang Ask AI, citations, and an AI Search switch.
The retrieval decision is recorded as an ADR. The release check for the corpus boundary is part of the release
scripts. Not done and not started: RAG milestone 3. The historical RAG material and the index were copied, not
regenerated.

## 4. Sybase, SQL Server and CloudWatch removal

**Decision.** `main` supports MySQL, PostgreSQL and MongoDB only. Sybase (SAP ASE) and SQL Server are out, and so is
CloudWatch. Reasons: simplicity and consistency across all clouds and all databases, Sybase needed customer-supplied
SAP media that RunShore cannot ship, and the RAG and refactoring work is the current focus. This is the recorded
exemption to the rule that every change applies to all databases. Full text:
`DECISION_RECORD_SYBASE_SQLSERVER_OUT_OF_MAIN.md`.

**Safety net first.** Before anything was removed, the last commit that contained Sybase and CloudWatch was kept:

| What | Where |
|---|---|
| Last commit with Sybase and CloudWatch | branch `feature/sybase` and tag `pre-sybase-cloudwatch-removal` (`708c8132`) |
| SQL Server work | branch `feature/sql-server-kubernetes` (`714477e7`) |
| Both branches and the tag | present on `origin` (checked on every push) |

**Order of removal.** CloudWatch first (`dcef839a`), then Sybase in small, separate steps so each could be tested and
undone on its own:

| Step | What was removed | Commit |
|---|---|---|
| 1 | Sybase from the Go backend | `9516a8f0` |
| 2 | Sybase from the web UI | `1cd577b3` |
| 3a | Deploy and destroy orchestrators | `44663b20` |
| 3b | Setup and installers (including the SAP media offer; installer group `sybase` became `podman`) | `a801d091` |
| 3c | Client-app scripts | `6a289080` |
| 4a | Platform scripts | `111902eb` |
| 4b | Splunk, PMM dashboards, New Relic and shared observability files | `aa4bf24f`, `96b85e6c`, `e2af422d` |
| 4c | Remaining references outside `tools/` | `0bfd1466` |
| 5 | Sybase-only files deleted from `main` (153 files, about 20,300 lines) | `4ca0fb66` |

After the steps: four stale Sybase and SAP media tests in `tools/tests` were retired because their scripts no longer
exist (`9ef74230`), and tests that check an unsupported engine is refused were kept.

**Kept on purpose.** `docs/`, `knowledge/`, the corpus, evaluation cases and release notes still mention Sybase; they
are history and the audit trail. `tools/` was outside the change, so `tools/activate_sybase.sh` and `docs/sybase-image.md`
remain.

**How to inspect or restore.** `git diff pre-sybase-cloudwatch-removal HEAD` shows what was removed;
`git checkout feature/sybase` returns to the last Sybase state.

**Evidence.** The Mac verification run and the Lima full test (`VALIDATION_EVIDENCE.md`) pass with the removal in
place. Whether a customer who needs Sybase or SQL Server can still be served from the branches was not tested.

**Open items.** Podman is needed by the MySQL and MongoDB workload builds but is not installed by default. The
retrieval corpus and eval cases still mention Sybase. Whether to also clear the Sybase leftovers in `tools/` is undecided.

## 5. Installers and security

| Item | Result |
|---|---|
| Go, Node, kubectl and k3s downloads | Verified before use (`bf8b2569`) |
| Helm (SEC-001) | Pinned release, SHA-256 checked, no pipe into a root shell (`15d4fe4f`) |
| AWS CLI (SEC-008) | Private temp folder; signature checked against a pinned key; real package verified on Lima |
| MongoDB Database Tools (SEC-016) | Same pattern; real package for the Lima host verified |
| k3s install script (SEC-007), vendor apt keys (SEC-009) | Open; judged low severity; not started |
| Repository visibility and history (SEC-004) | Repository now private; quick scan for key-format secrets found none; full scan still to do |

Each fix has a test that uses throwaway keys and a fake package, passes, and fails against the old code. See
`SECURITY_REMEDIATION_REGISTER.md` for severity, residual risk and what was not verified.

## 6. Environment and identity

- Lima now runs entirely from `~/runshore-core`. The old stack was stopped, the boot service repointed and the result
  verified after a VM restart (19 passes, 0 failures).
- Commits from 25 Dec onward use the `linussbap` identity. Earlier commits carry other names. History was not
  rewritten and a rewrite is not approved. `.mailmap` shows the older names as `linussbap` in `git log`.

## 7. Not done, not verified

- A real install of the verified installers on a clean host (NEEDS VERIFICATION).
- Cloud deploy, destroy and the verification gate on AWS, Azure and GCP (NOT RUN: no cloud account used).
- Database login from the new stack to a real database (no database pods deployed).
- `scripts/release/install_test.sh` and `test_release.sh` (NOT RUN: need a release tarball).
- `shellcheck` (not installed; install needs approval), and the Windows `.ps1` scripts.
- Full-history secret scan (SEC-004), TLS per boundary (SEC-015).
- Removal of legacy and duplicate files (listed in `SCRIPT_INVENTORY.md`): not started, needs approval per item.
- Documents still NOT STARTED: `ENGINEERING_GOVERNANCE`, `SCRIPT_ENGINEERING_STANDARD`, `SCRIPT_REFACTORING_PLAN`,
  `SCRIPT_VALIDATION_STANDARD`, `SECURITY_STANDARD`, `THREAT_MODEL`, `SOURCE_RECONCILIATION`, `RELEASE_AND_HANDOVER`.
