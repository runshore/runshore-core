# 02 System Architecture and Repository Guide

_Markdown copy of docs/Database_Assessment_Platform_V1_Showcase/02_System_Architecture_and_Repository_Guide.docx, made so Ask AI and LEARN can read it (they read Markdown only). The Word file stays the original._

**ENGINEERING SHOWCASE / VERSION 1**

System Architecture & Repository Guide

Component responsibilities, data flows, directory map and runtime contracts

<table>
<tbody>
<tr class="odd">
<td><p><strong>AUDIENCE</strong></p>
<p><strong>Technical managers • Staff / senior engineers • Platform, SRE and database engineering reviewers</strong></p></td>
</tr>
</tbody>
</table>

Prepared: 28 October 2026 | Prepared by: \[REPOSITORY OWNER\] | Source: captured repository paths and timestamped operational evidence

*Privacy note: personal names, local home paths, AWS account identifiers and account-specific ARNs are replaced with placeholders. No credential values are included.*

# 1\. Purpose and system boundary

The platform provides a repeatable interface and automation layer for database lifecycle operations and resilience assessment. It separates the user-facing control plane from the database data plane and gives each database a focused operational module while sharing orchestration, scope resolution, evidence and telemetry utilities.

## Architectural principles

  - Scope-aware execution: the active Docker/Kubernetes/cloud scope is resolved explicitly; connection discovery should be read-only and must not silently switch execution contexts.

  - Database-specific runbooks: recovery and HA behaviour belongs near the database implementation; shared helpers should handle common orchestration and evidence patterns.

  - Evidence before dashboards: scripts write source evidence first; result aggregation and metrics are downstream representations.

  - Fail safely: context, credentials, database health and destructive operations require explicit checks; teardown must distinguish intended resources from unrelated infrastructure.

  - Secrets are never evidence: credentials must be masked in the UI and absent from logs, screenshots, result records and published interview materials.

# 2\. Logical architecture


*Figure 1. Component context. The metrics path is shown as a downstream flow from run evidence and result publishing.*

## Component responsibilities

| **Component**              | **Observed location**                                  | **Responsibility**                                                                                                             |
| -------------------------- | ------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------ |
| React frontend             | ui/frontend/src                                        | Admin/Setup and operational views; React hooks, services and panels manage request/loading/error state.                        |
| Node proxy                 | ui/frontend/src/server/proxy.js                        | Forwards UI connection-info requests to the backend service and turns backend failures into user-facing responses.             |
| Go/Gin API                 | ui/backend/routes/connectioninfo.go and related routes | Connection discovery, scope-aware routing and UI backend endpoints; keeps connection metadata separated from secret retrieval. |
| Scope/platform helpers     | ui/backend plus platform/lib and scope package         | Resolve execution context, query Docker/Kubernetes state and centralize reusable logic.                                        |
| Database runner modules    | db-platform/\<database\>                               | Per-engine deployment, PITR, failover, replication, workload and evidence flows.                                               |
| Cloud/orchestration        | platform/cloud                                         | Provider-level deploy/destroy orchestration and shared cloud credential setup.                                                 |
| Observability integrations | observability/                                         | Registration, service configuration, dashboards and vendor-specific workflows.                                                 |
| Results and evidence       | db-platform/\*/runtime, runtime/results                | Test output, evidence files, append-only ledger and generated runtime data.                                                    |

# 3\. Request flow: connection information

1.  The user opens Connection Info; the frontend hook tracks open/loading/error/data state and calls the connection-info service.

2.  The Node proxy forwards a request to the Go backend. The inspected frontend service uses a local proxy base on port 9999; backend routes are registered under /api/v1/connection-info.

3.  The backend resolves the active scope. For Docker it inspects relevant containers; for Kubernetes it resolves a kubectl context and discovers database pods, services and observability services.

4.  Connection metadata is returned without putting database passwords in the normal connection-info payload. Credential retrieval has a separate route, which must remain access-controlled.

5.  The UI displays discovered endpoints, service/pod commands and readiness metadata. Discovery errors should be distinct from “not deployed” and not silently masked.

<table>
<tbody>
<tr class="odd">
<td><p><strong>Implementation observation</strong></p>
<p>The inspected Kubernetes discovery code loops over four database definitions and issues multiple kubectl calls per database plus separate observability discovery calls. This is a plausible source of connection-info latency. Optimise by measuring command timings and reducing redundant API calls—not by weakening checks or broadening selectors.</p></td>
</tr>
</tbody>
</table>

# 4\. Database operation lifecycle


*Figure 2. PITR assessment lifecycle; exact backup/restore primitives vary by database operator.*

A representative PITR run validates preconditions, creates a real backup, records a marker or recovery target, performs recovery, validates expected and absent records, writes a verdict and timestamped evidence, updates the shared results ledger, and publishes metrics. A passing result requires data assertions in addition to resource completion.

| **Engine** | **Observed platform pattern**                                                   | **Evidence-backed behaviour**                                                                                                                                                        |
| ---------- | ------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| MySQL      | Percona XtraDB Cluster (PXC), HAProxy, PXC operator, S3 backup storage          | PITR assessment completed and customer-order scorecard passed in the captured run. Later snapshot showed 2/3 containers ready on one PXC pod before a subsequent successful destroy. |
| PostgreSQL | CloudNativePG cluster / primary and streaming replicas                          | Replication test verified marker consistency and read-only recovery state. A later PITR run reported 526 seconds after timestamp correction.                                         |
| MongoDB    | Percona Server for MongoDB replica set (PSMDB), PBM/PITR path                   | Failover elected a new primary, preserved the marker, and recovered 3/3 members; PITR run recorded 163 seconds.                                                                      |
| Sybase     | Namespace and connection metadata definitions are present in the reviewed paths | No AWS PITR overall record appeared in the reviewed shared ledger; do not claim this coverage without new evidence.                                                                  |

# 5\. Repository map


*Figure 3. High-level source map. Individual provider-specific directories may vary.*

| **Directory / path pattern** | **What belongs here**                                                              | **How to use it**                                                                                          |
| ---------------------------- | ---------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| ui/frontend/                 | React application, hooks, services, visual panels, Node proxy                      | Start here for browser behaviour, request cadence, loading/error state and presentation.                   |
| ui/backend/                  | Go application, Gin routes, AI/tool integrations, backend tests                    | Start here for API contract, authorization, scope routing and server-side orchestration.                   |
| db-platform/mysql/           | PXC deployment, PITR, failover/replication helpers, workloads and runtime evidence | Database-specific lifecycle and assessment implementation.                                                 |
| db-platform/postgres/        | CNPG deployment, PITR, HA/replication helpers and evidence                         | Use to trace PostgreSQL lifecycle and compare shared patterns with other engines.                          |
| db-platform/mongodb/         | PSMDB deploy, PITR, failover/replication and evidence                              | Use for replica-set/PBM operations and MongoDB-specific assertions.                                        |
| db-platform/sybase/          | Database-specific implementation surface where present                             | Verify actual lifecycle coverage before presenting it as release-supported.                                |
| platform/cloud/aws/          | AWS orchestrator, deploy/destroy helpers, backup cleanup                           | Review account/context guards before any destructive operation.                                            |
| platform/cloud/shared/       | Shared credential provisioning/setup scripts                                       | Source of shared provisioning behaviour; avoid duplicated credential logic per entry point.                |
| platform/lib/                | Reusable runtime helpers, cleanup, results ledger and evidence parsing             | Shared invariants and telemetry contracts; changes here can affect all engines.                            |
| observability/newrelic/      | Registration and dashboard definitions/builders                                    | Metric labels, publishing and dashboard query consistency.                                                 |
| observability/pmm/           | PMM registration, database service integration and lifecycle scripts               | Database service discovery/registration; validate per-engine authentication scope.                         |
| observability/splunk/        | Splunk deployment, HEC setup and integration configuration                         | Log ingestion and observability service lifecycle.                                                         |
| scripts/runtime/             | Start/stop and in-flight operation management                                      | Review cleanup sequencing and protection against stopping unrelated activity.                              |
| scripts/release/             | Release packaging and release tests                                                | Use as the release gate; require clean test output and packaging inspection.                               |
| shared/secrets/runtime/      | Per-database runtime credential/config files                                       | Sensitive input. Never commit secrets or include values in the documentation pack.                         |
| shared/state/                | Persisted scope and application/deployment state                                   | Used for orchestration state; validate contents and avoid publishing environment-specific identity values. |
| runtime/                     | Generated logs, evidence, result records and operational outputs                   | Source of test artifacts, not the canonical location for implementation code.                              |

# 6\. Results and observability contract

The shared results ledger is implemented in platform/lib/results\_ledger.py. Its documented inputs include PITR evidence files under db-platform/\<database\>/runtime/evidence/\<scope\>/ and failover/replication result files under runtime/failover and runtime/replication. The ledger stores run identifiers, test/check, database, scope, outcome, detail, start/end epoch, duration, version/commit and evidence path.

Timing defect history matters: older records for multi-minute assessments showed durations of 0–1 seconds when the evidence lacked usable Start/Timestamp fields. Explicit Start and Timestamp fields and the later PostgreSQL 526-second run demonstrated the intended timing contract. A V1 release test should validate duration end-to-end from evidence to ledger to dashboard for every supported engine.

# 7\. Credential lifecycle: target V1 contract


*Figure 4. Desired save-and-sync design. This is a target requirement, not a claim of implementation completion.*

  - Admin and Setup must call one authorized backend save-and-sync path.

  - The save operation must replace the intended key/value entries atomically instead of appending duplicates; preserve unrelated settings and restrictive file permissions.

  - Kubernetes Secret updates should apply in place, not delete the Secret before recreating it.

  - The browser must not receive stored secret values on reload. Secret fields should be masked; blank means retain existing credentials unless the UI explicitly says otherwise.

  - Return “saved and synchronised” only after verification. If Kubernetes is not present during Setup, represent synchronisation as pending and complete it during deployment.

  - Avoid printing credentials or passing them through command-line arguments where safer input mechanisms are practical. Use least-privilege AWS policies and a documented rotation process.

# 8\. Operational safety and destructive boundaries

AWS/EKS operations in the evidence use an account/context validation guard. The reviewed MySQL destroy run intentionally removed the PXC workload, namespace, backup S3 bucket and dedicated backup IAM user; the account-specific values are redacted here. This is successful teardown evidence, not proof that a complete fresh environment rebuild is reliable.

Before a destroy or rebuild, verify the intended cloud account and cluster context, inspect the plan, ensure retention expectations for backup data are understood, and confirm required credentials can be recreated from the Admin/Setup source of truth. Database resource health, backup storage and IAM identity should be tested as separate dependencies.

# 9\. Design decisions and trade-offs

| **Decision**                     | **Benefit**                                                                                   | **Trade-off / control**                                                                                            |
| -------------------------------- | --------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------ |
| Per-database module layout       | Database-specific commands remain close to their implementation; engine quirks stay explicit. | Similar patterns can drift; use comparison tests and shared helper contracts.                                      |
| Shell + Go + React orchestration | Fits the mixed operational toolchain and provides both UI and scriptable workflows.           | Process execution, shell quoting and environment handling require strict validation and redaction.                 |
| Evidence-file-first test design  | Human-auditable records are available even if dashboards lag.                                 | Output schemas and timestamps must be versioned and consistent.                                                    |
| Kubernetes operator usage        | Leverages mature database-specific controllers.                                               | Recovery behaviour depends on operator status, storage, secrets and resource lifecycle—not only a shell exit code. |
| Local runtime config files       | Practical for CLI provisioning and tests.                                                     | Long-lived secrets on disk require restrictive permissions, exclusion from Git and a clear synchronization policy. |

# Appendix: key paths for a live walkthrough

  - \`ui/frontend/src/hooks/useConnectionInfo.js\` — lifecycle of Connection Info panel state.

  - \`ui/frontend/src/services/connectionService.js\` — HTTP client functions for connection discovery.

  - \`ui/backend/routes/connectioninfo.go\` — scope-aware discovery, database definitions and observability metadata.

  - \`platform/lib/results\_ledger.py\` — evidence parser and result/duration ledger.

  - \`db-platform/mysql/pitr/kubernetes/run\_pitr\_demo.sh\` — PXC PITR workflow; validate latest local version before presenting.

  - \`db-platform/postgres/runtime/evidence/aws/assessment\_20261028\_144408\_result.txt\` — reported PostgreSQL timing-fix validation run.

  - \`db-platform/mongodb/runtime/evidence/aws/assessment\_20261028\_111749\_result.txt\` and \`runtime/failover/mongodb/kubernetes/failover\_20261028\_093045/result.txt\` — MongoDB PITR and failover examples.
