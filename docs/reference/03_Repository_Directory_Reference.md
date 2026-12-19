# 03 Repository Directory Reference

_Markdown copy of docs/Database_Assessment_Platform_V1_Showcase/03_Repository_Directory_Reference.docx, made so Ask AI and LEARN can read it (they read Markdown only). The Word file stays the original._

**ENGINEERING SHOWCASE / VERSION 1**

Repository Directory Reference

A practical guide to where code, operations, evidence and configuration live

<table>
<tbody>
<tr class="odd">
<td><p><strong>AUDIENCE</strong></p>
<p><strong>Hiring manager • Maintainer • New engineer onboarding</strong></p></td>
</tr>
</tbody>
</table>

Prepared: 28 October 2026 | Prepared by: \[REPOSITORY OWNER\] | Source: captured repository paths and timestamped operational evidence

*Privacy note: personal names, local home paths, AWS account identifiers and account-specific ARNs are replaced with placeholders. No credential values are included.*

# How to navigate the codebase

Use this document as a map, then follow the active call path rather than browsing randomly. Begin with the top-level UI or cloud orchestrator for entry points; move into the database-specific module for the operation; finish at the runtime evidence and shared result publisher to verify what happened.


*Figure 1. Major source and evidence areas.*

# Top-level directory guide

| **Path**       | **Contents and responsibility**                                                 | **Typical question it answers**                                                |
| -------------- | ------------------------------------------------------------------------------- | ------------------------------------------------------------------------------ |
| ui/            | Frontend, proxy, backend API, route handlers and AI/tool support.               | What does the UI request, and how does the backend answer?                     |
| db-platform/   | Per-engine lifecycle and resilience automation.                                 | How is this database deployed, backed up, restored, failed over or replicated? |
| platform/      | Shared provider orchestration, utility libraries, config and evidence plumbing. | What should be consistent across databases and scopes?                         |
| observability/ | Vendor setup, database registration, dashboards and log integration.            | How does this platform become visible to the operator?                         |
| scripts/       | Release package checks and runtime lifecycle helpers.                           | How is the app started/stopped safely, and what gates a release?               |
| shared/        | Runtime secrets/configuration and state consumed by deployers.                  | What environment input is canonical for the configured platform?               |
| runtime/       | Generated logs, results, failover/replication evidence and runtime state.       | What did a run actually do and what was its outcome?                           |
| docs/          | User guides, demos, architecture and operating documentation.                   | How should an engineer or reviewer understand and operate the system?          |

# Database module anatomy

The standard database module is organized by operation rather than by one monolithic deploy script. The exact subdirectory set varies by engine; use the listing below as the intended navigation pattern, and confirm a particular directory exists before assuming feature parity.

| **Path pattern**                | **Responsibility**                                                    | **Evidence expected**                                                                                                     |
| ------------------------------- | --------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| db-platform/\<db\>/deploy/      | Create database engine/operator resources and supporting services.    | Deployment log, ready database pods/cluster state, service endpoints.                                                     |
| db-platform/\<db\>/pitr/        | Run backup, establish recovery point, restore and validate data.      | \`runtime/evidence/\<scope\>/assessment\_\<run\>\_result.\*\` with explicit Start, Timestamp, Result and validation rows. |
| db-platform/\<db\>/failover/    | Exercise primary/node failure and confirm automatic recovery.         | \`runtime/failover/\<db\>/\<scope\>/\<run\>/result.txt\` with old/new primary and data-marker checks.                     |
| db-platform/\<db\>/replication/ | Validate writes propagated from primary to replica and capture state. | \`runtime/replication/\<db\>/\<scope\>/\<run\>/result.txt\`, marker comparison and delay.                                 |
| db-platform/\<db\>/workload/    | Start and stop optional synthetic workloads.                          | Workload lifecycle log and clear STOPPED/IDLE/STARTED state.                                                              |
| db-platform/\<db\>/runtime/     | Generated test evidence and database runtime artifacts.               | Timestamped artifacts; avoid committing mutable runs unless policy says otherwise.                                        |

# Shared platform and telemetry paths

| **Path**                           | **Why it matters**                                                             | **Review guidance**                                                                                                                                |
| ---------------------------------- | ------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------- |
| platform/cloud/aws/orchestrator/   | Top-level AWS deploy/destroy entry points.                                     | Verify account, region, active EKS context, plan, and destructive scope.                                                                           |
| platform/cloud/aws/destroy/        | AWS cleanup helpers including backup-storage purging.                          | Treat as destructive: review bucket/IAM target guards and explicit authorization gates.                                                            |
| platform/cloud/shared/             | Credential provisioning shared across cloud/database workflows.                | Do not duplicate key management in separate UI and setup handlers; maintain one canonical save path.                                               |
| platform/lib/results\_ledger.py    | Parses run evidence, records outcome/start/end/duration and evidence location. | Test timing precision and parse fallback on every engine; never let duration default to a filename-derived near-zero when better timestamps exist. |
| platform/lib/ship\_results.py      | Result metric publication path referenced by dashboard builders.               | Verify event fields and labels against the dashboard query contract.                                                                               |
| observability/newrelic/dashboards/ | New Relic dashboard definitions/builders.                                      | Use correct database/scope filters and time ranges; confirm the new run is visible after publication.                                              |
| observability/pmm/registration/    | PMM server/client and database service registration.                           | Credentials are sensitive; ensure unregister is scoped and does not affect other databases.                                                        |
| observability/splunk/              | Splunk deployment and integrations.                                            | Verify endpoint, HEC token handling, port-forward ownership and teardown.                                                                          |
| scripts/runtime/                   | Lifecycle management, stopping in-flight operations and cleanup.               | Protect caller process and unrelated platform operations.                                                                                          |
| scripts/release/                   | Packaging/release tests and release validation.                                | Run tests from a clean checkout; inspect packaged files and confirm generated secrets are excluded.                                                |

# Runtime output conventions

  - \`db-platform/\<db\>/runtime/evidence/\<scope\>/\` — PITR result evidence; filenames use an assessment run ID.

  - \`runtime/failover/\<db\>/\<scope\>/\<run\>/result.txt\` — failover outcome and final state.

  - \`runtime/replication/\<db\>/\<scope\>/\<run\>/result.txt\` — replication assertions and observed delay.

  - \`runtime/results/results.jsonl\` — append-only ledger containing one record per test/check; dashboarding and result publication are downstream.

  - Operational logs commonly contain timing and cloud resource identifiers. Before sharing them externally, redact absolute paths, account IDs, ARNs, secret/token values, internal endpoints and personal names.

# Recommended debugging route

1.  Start with the final run result and overall verdict; identify the run ID and exact relative evidence path.

2.  Read the evidence body for data assertions and timestamps. Do not infer PASS only from Kubernetes objects existing or a process exiting zero.

3.  Compare the corresponding ledger record and check its start/end/duration fields.

4.  Check metric publication and dashboard queries only after source evidence and ledger are correct.

5.  For scope-sensitive operations, verify current context/account before running any command that changes infrastructure.

6.  For cross-engine defects, compare the same lifecycle and evidence contract across MySQL, PostgreSQL and MongoDB; do not assume Sybase feature parity without a matching run record.
