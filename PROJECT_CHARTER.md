# RunShore Project Charter

Engineering charter for the `runshore-core` repository. Version `2.0.0-dev`. Written 2026-12-24 at commit `15d4fe4f`.
This is the engineering view. The commercial charter is kept separately under `docs/reference/`.

## 1. Purpose

RunShore is an AI-assisted database assessment and platform-engineering product. One UI deploys, monitors,
assesses and tears down production-style database clusters on local Kubernetes (K3s with containerd) and on
AWS, Azure and GCP, and it can prove the result: recovery with evidence, and a destroy that fails if anything
billable is left behind.

`runshore-core` is the single authoritative repository for that product. Other copies (the original
development repository, the macOS, Lima and Windows working copies and the release candidate) are sources
that were reconciled into it, not parallel masters.

## 2. Scope

**In scope (main branch)**

- Databases: MySQL (Percona XtraDB Cluster), PostgreSQL (CloudNativePG), MongoDB (Percona Server for MongoDB).
- Environments: local K3s/containerd, AWS EKS, Azure AKS, Google GKE.
- Observability: PMM, New Relic, Splunk.
- Ask AI (read-only, cites its sources) and LEARN.
- Script engineering, security hardening and platform validation of the above.

**Out of scope for main**

- Sybase ASE and Microsoft SQL Server. Both were removed from `main` on purpose and are preserved with an audit trail:
  branches `feature/sybase` and `feature/sql-server-kubernetes`, and the tag `pre-sybase-cloudwatch-removal`.
  The decision, reasons and removal commits are in `docs/engineering/DECISION_RECORD_SYBASE_SQLSERVER_OUT_OF_MAIN.md`.
  Either can be offered to a customer from its branch.
- CloudWatch (removed with the same tag).
- Docker and Minikube as Linux runtime dependencies. The container path is Podman or containerd, an OCI archive,
  then import into K3s containerd.

## 3. Ownership and contact

- Owner and author: linussbap, RunShore (runshore.co.uk).
- GitHub: the `runshore` organisation owns the repository; `CODEOWNERS` names the owner account for every path.
- `.mailmap` shows one author name in `git log`. History was not rewritten.

## 4. Engineering principles

1. **Evidence over assertion.** Nothing is called done without evidence that it works. Code being present, a syntax
   check passing or a clean Git tree is not evidence of working behaviour.
2. **Small, reversible steps.** One logical change per commit. Each change is tested before and after, backed up,
   and rolled back automatically on failure.
3. **Consistency.** A change to one cloud applies to all three together, and a change to one database applies to
   all, unless an exemption is written down (Sybase and SQL Server are the recorded exemption).
4. **Idempotent and simple.** Scripts can be re-run safely and start from a clean state.
5. **No casual interface changes.** Command-line arguments, environment variable names, exit codes, paths, database
   behaviour and Kubernetes operations are not changed without a written impact analysis. Scripts that look similar
   are not merged for that reason alone.
6. **Local and cloud stay separate.** Local (K3s) material and cloud (AWS, Azure, GCP) material are kept apart in
   code, docs and evidence.
7. **Secrets never enter the repository.** Names may be discussed; values are never printed, logged or committed.

## 5. Status vocabulary

Work is reported with one of these labels:

| Label | Meaning |
|---|---|
| COMPLETE | Finished and verified, with the evidence recorded |
| IN PROGRESS | Being worked on |
| BLOCKED | Cannot proceed; the blocker is stated |
| NOT STARTED | Planned only |
| NEEDS VERIFICATION | Believed done but not yet proven |

## 6. Source of truth and history

- `main` is the published line. Large changes are developed on a branch and merged fast-forward.
- Removed capabilities live on named branches and tags, never only in someone's working copy.
- Commits are made as `linussbap <linick@runshore.co.uk>`. Earlier commits carry other names; `.mailmap` shows them as linussbap. A history rewrite needs explicit approval and is not planned.
- `.runshore-backups/` holds dated change backups and is kept for now; a keep-or-archive decision is open.

## 7. Quality and security

- The release gate is `scripts/ci/quality_gate.sh` (secrets, shell, Go, frontend, tidiness, cloud parity).
- Security findings are recorded with severity, exploitability, remediation, validation evidence and residual risk.
  The platform is not claimed to be free of vulnerabilities. TLS is assessed per trust boundary.
- Standards and registers are listed in section 8 as they are written.

## 8. Engineering documents

| Document | State at 2026-12-24 |
|---|---|
| `docs/engineering/REPOSITORY_STRUCTURE.md` | Written |
| `docs/engineering/DECISION_RECORD_SYBASE_SQLSERVER_OUT_OF_MAIN.md` | Written |
| `docs/engineering/PLATFORM_ARCHITECTURE.md` | Written |
| `docs/engineering/SCRIPT_INVENTORY.md` | Written |
| `ENGINEERING_GOVERNANCE`, `SCRIPT_ENGINEERING_STANDARD`, `SCRIPT_REFACTORING_PLAN`, `SCRIPT_VALIDATION_STANDARD` | NOT STARTED |
| `docs/engineering/SECURITY_REMEDIATION_REGISTER.md` | Written |
| `SECURITY_STANDARD`, `THREAT_MODEL` | NOT STARTED |
| `docs/engineering/VALIDATION_EVIDENCE.md` | Written |
| `docs/engineering/REFACTORING_PROGRESS.md` | Written |
| `docs/engineering/SOURCE_RECONCILIATION.md` | Written |
| `docs/engineering/RELEASE_AND_HANDOVER.md` | Written |

(Documents marked NOT STARTED do not exist yet. They are listed so the gaps are visible, not hidden.)

## 9. Licence

All rights reserved; the code is published to be read and evaluated. See `LICENSE` and `THIRD_PARTY_NOTICES.md`.
