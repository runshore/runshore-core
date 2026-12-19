# Database Platform Engineering Framework

## Project Charter

Version: 2.1 Status: Living Document Last updated: 2026-10-12

------------------------------------------------------------------------

# Vision

Build an open, modular Database Platform Engineering Framework that
enables engineering teams, startups and consultants to deploy, observe,
assess and validate database platforms using repeatable, idempotent
automation.

The framework provides a consistent operational model across multiple
databases, observability platforms and cloud providers while generating
evidence that backup, recovery, observability and operational readiness
have been successfully validated.

The framework is intended to demonstrate modern Platform Engineering,
SRE and Database Engineering practices.

The framework also provides an optional AI-assisted database
architecture workflow that turns structured source data and user
requirements into an approved database build contract, deterministic
deployment, validated data load and evidence-backed architecture report.

------------------------------------------------------------------------

# Mission

Provide a reusable engineering platform capable of:

-   Deploying supported databases
-   Deploying observability platforms
-   Registering monitored services
-   Executing realistic database workloads
-   Validating backup strategies
-   Executing Point-in-Time Recovery (PITR)
-   Producing operational evidence
-   Generating engineering reports
-   Profiling structured source data
-   Interactively designing databases with an optional LLM
-   Defining indexes, constraints, partitions, views and stored
    procedures
-   Producing approved database build contracts
-   Loading and reconciling customer data
-   Generating architecture and design-decision reports

------------------------------------------------------------------------

# Data-to-Database Workflow

The platform simplifies the path from source data to an operational
database.

SOURCE DATA
    ↓
PROFILE
    ↓
AI-ASSISTED DESIGN (OPTIONAL)
    ↓
DATABASE BUILD CONTRACT
    ↓
USER APPROVAL
    ↓
DEPLOY / CONFIGURE / LOAD
    ↓
RECONCILE / VALIDATE
    ↓
OBSERVE / ASSESS
    ↓
REPORT

The LLM assists with analysis, design and explanation. The deterministic
platform remains responsible for validation, platform-specific
generation, execution, reconciliation and evidence. The LLM must not
directly mutate a production database.

------------------------------------------------------------------------

# AI Database Architect

The AI Database Architect is an optional interactive design capability.
Users may describe workload and operational intent in natural language.

Example instructions include:

-   Build this dataset for PostgreSQL.
-   Orders will grow by five million rows per month.
-   Most queries search by customer and order date.
-   Partition orders monthly.
-   Add indexes for reporting.
-   Create a stored procedure to cancel an order.
-   Do not allow shipped orders to be cancelled.
-   Retain audit data for seven years.
-   Show how the design differs on MySQL and Sybase ASE.

The AI Database Architect may infer candidate schemas, keys,
relationships and data types; recommend indexes and partitioning;
propose constraints, views and stored procedure behaviour; identify data
quality risks; and explain platform-specific trade-offs.

AI-generated design remains advisory until approved by the user.

------------------------------------------------------------------------

# Database Build Contract

Approved intent is stored as a machine-readable contract describing the
target platform, source datasets, tables or collections, data types,
keys, constraints, indexes, partitioning, views, stored procedures,
retention, load order, transformations, validation and reconciliation
rules.

The build contract is the boundary between AI-assisted reasoning and
deterministic execution. Platform adapters compile the same logical
contract into supported platform implementations.

------------------------------------------------------------------------

# Supported Source Data

## Phase 1

-   CSV
-   JSON
-   JSONL
-   SQL dumps
-   Supported native database dumps

## Phase 2

-   Parquet
-   Excel workbooks

## Future / Legacy Integration

-   XML
-   Direct source database connections
-   Additional structured export formats

Document, image, audio and video ingestion are outside the initial
database-ingestion scope.

------------------------------------------------------------------------

# Data Ingestion Contract

Discover → Profile → Infer → Design → Approve → Compile → Deploy → Load → Reconcile → Validate → Evidence → Report

Every source adapter produces a normalized source profile. Every target
adapter consumes an approved build contract. Every load produces
reconciliation evidence.

------------------------------------------------------------------------

# Engineering Principles

Every component must satisfy the following principles. Three come first
and apply to everything -- code, scripts, installers, releases and
documentation: Simple, Consistent, Idempotent.

## Simple

One command per job, and one obvious way to do it.

-   Install: `bash setup/setup.sh` -- it detects the operating system and
    offers the installer for anything missing.
-   Release: `release.sh` -> `package_release.sh` -> `test_release.sh`.
-   One script per action, shared across scopes wherever possible; no
    clever per-case variants.
-   Messages say plainly what happened and what to do next.
-   A client never needs to read code to install, run or recover the
    platform.

------------------------------------------------------------------------

## Consistent

The same rule applies everywhere unless an exemption is written down
with its reason.

-   Databases: a change to one of MySQL, PostgreSQL, MongoDB or Sybase is
    applied to all of them.
-   Clouds: a change to one of AWS, Azure or GCP is applied to all of
    them.
-   Operating systems: macOS and Linux behave the same; only the
    operating-system-specific parts differ. Windows is planned for
    version 3.
-   Observability: every database is deployed with an observability
    tool; MySQL is always deployed with PMM.
-   Recorded exemptions: Sybase ASE needs an SAP image built by the
    client from their own SAP installer (not shipped).

------------------------------------------------------------------------

## Idempotent

Running any deployment, script, installer or release step multiple
times must converge to the same desired state.

-   Work already done is detected, skipped and reported as such
    ("installed -- skipping", "ALREADY").
-   Nothing is half-applied: a step that fails leaves the system as it
    was (changes are put back).
-   Re-running never duplicates resources and never overwrites existing
    data, passwords or credentials.

No manual cleanup should normally be required.

------------------------------------------------------------------------

## Validation Driven

Every lifecycle stage must include validation.

Deploy

↓

Validate

↓

Proceed

No subsequent stage executes until validation succeeds.

------------------------------------------------------------------------

## Deterministic

Deployments should never depend on timing assumptions.

Every operation waits for explicit readiness.

Examples

-   PRIMARY elected
-   Database accepting connections
-   PBM available
-   PMM registration complete

------------------------------------------------------------------------

## Modular

Every platform implements the same contract.

Databases should never require UI changes.

Observability providers should never require backend changes.

Cloud providers should never require assessment changes.

------------------------------------------------------------------------

## Plugin Architecture

Platforms are discovered from metadata.

The control plane should avoid hardcoded platform knowledge wherever
possible.

------------------------------------------------------------------------

## Docker First

The local Docker platform is the engineering proving ground.

Cloud deployments reuse the same lifecycle.

------------------------------------------------------------------------

# Platform Layers

The framework consists of independent layers.

React UI

↓

Go Control Plane

↓

Platform Orchestration

↓

Database Platforms

↓

Observability Platforms

↓

Assessment Engine

↓

Evidence & Reporting

↓

Cloud Infrastructure

------------------------------------------------------------------------

# Supported Database Platforms

Current

-   PostgreSQL
-   MySQL
-   MongoDB

Legacy

-   Sybase ASE (reference implementation only)

Future

-   MariaDB
-   SQL Server
-   Oracle
-   Redis
-   Cassandra

------------------------------------------------------------------------

# Supported Observability

Current

-   PMM
-   New Relic
-   Splunk

Planned

-   CloudWatch
-   Datadog
-   Catchpoint

------------------------------------------------------------------------

# Platform Contract

Every database platform implements

bootstrap/ backup/ assessment/ restore/ recovery/ validation/ tools/
shared/ runtime/ metadata.yaml

Every platform supports

Deploy

Validate

Assessment

Destroy

------------------------------------------------------------------------

# Observability Contract

Every provider supports

Deploy

Register

Validate

Unregister

Destroy

------------------------------------------------------------------------

# Assessment Contract

Every assessment follows the same workflow.

Prepare

↓

Schema

↓

Seed

↓

Backup

↓

PITR Marker

↓

Workload

↓

Failure

↓

Restore

↓

Validation

↓

Evidence

↓

Report

The assessment contract never changes.

Only the platform implementation changes.

------------------------------------------------------------------------

# AI Design Reporting

Reporting is a first-class capability. The platform must explain not
only what was built, but why it was built and whether it was proven.

Reports may include:

-   Source files and rows analysed
-   Null, duplicate, encoding and data-quality analysis
-   Candidate keys and inferred relationships
-   User requirement, AI proposal, user decision and approved
    implementation
-   Tables, collections, data types and constraints
-   Indexes, partitions, views, stored procedures and functions
-   Source-to-target mappings
-   Source, loaded and rejected row counts
-   Reconciliation and validation results
-   Database readiness, replication, backup, PITR and observability
    status

The complete chat transcript is not required as evidence. Only material
requirements, proposals and approved design decisions are retained.

Initial report formats are HTML, JSON and CSV evidence. PDF is planned.

Example runtime structure:

runtime/database-architect/<run-id>/
├── database-contract.yaml
├── source-profile.json
├── design-decisions.json
├── build-plan.yaml
├── generated-sql/
├── validation.json
├── reconciliation.csv
├── evidence/
└── reports/
    ├── executive-report.html
    ├── technical-report.html
    └── database-architect-report.json

------------------------------------------------------------------------

# Current Milestone

Complete local platform convergence.

Success criteria

✓ PostgreSQL assessment passes

✓ MySQL assessment passes

✓ MongoDB assessment passes

✓ PMM validated

✓ New Relic validated

✓ Splunk validated

✓ End-to-end workflow executable from the React UI.

------------------------------------------------------------------------

# Cloud Roadmap

Phase 1

Local Docker Platform

Phase 2

Terraform

↓

AWS

↓

Kubernetes

↓

Amazon EKS

Phase 3

Azure

Phase 4

Google Cloud Platform

Cloud deployments reuse the local platform lifecycle.

------------------------------------------------------------------------

# Long-Term Vision

Support startups by providing a self-service engineering platform
capable of:

Connecting existing databases

Deploying reference applications

Generating realistic workloads

Monitoring applications using PMM, New Relic, Splunk, CloudWatch,
Datadog and Catchpoint

Executing backup and recovery assessments

Producing engineering evidence

Generating operational readiness reports

The platform measures not only infrastructure health but application
behaviour and customer experience.

------------------------------------------------------------------------

# Definition of Done

A platform is complete when

✓ Deployment is idempotent

✓ Validation succeeds

✓ Assessment completes successfully

✓ Observability registration succeeds

✓ Evidence is produced

✓ Reports are generated

✓ The complete lifecycle is executable from both

-   CLI

-   React UI

without manual intervention.

------------------------------------------------------------------------

# Current Priority

## Cloud Database Estate Revalidation

Revalidate the proven cloud database deployment lifecycle before
introducing the AI Database Architect execution layer.

EKS → Storage → PostgreSQL / CNPG → MySQL / PXC → Sybase ASE / EC2 → Observability Registration → Telemetry Validation → Evidence → Destroy

After cloud database and observability convergence, complete the
AI Agent operational intelligence layer before introducing the webhook
and GitOps implementation phases.

The AI Agent is the operational intelligence and explanation layer for
the platform. It consumes authoritative platform state, database
runtime state, workload and activity state, backup and recovery state,
assessment evidence, observability registration, telemetry and
execution/lifecycle evidence.

The AI Agent must distinguish observed facts from inference and
correlation. Telemetry correlation may identify relationships between
database activity, workload behaviour, assessment events and
observability signals, but must not be presented as causal proof unless
the evidence establishes causality.

The deterministic platform remains responsible for deployment,
configuration, validation, execution, reconciliation and evidence.
The AI Agent does not become a second orchestration layer and must not
directly mutate infrastructure or production databases.

### Implementation Sequence

The implementation sequence is intentionally ordered:

AI AGENT
   ↓
WEBHOOKS
   ↓
ARGO CD / GITOPS

### Phase 1 — AI Agent

Complete the AI Agent as the primary client-facing intelligence layer.

The AI Agent must be able to:

- Explain the current platform state.
- Discover supported database platforms and capabilities.
- Explain database deployment, availability and runtime state.
- Explain database connectivity, authentication and privilege state
  where the platform exposes those facts.
- Explain backup, recovery, PITR and assessment status.
- Read and explain assessment evidence and execution history.
- Explain observability registration separately from telemetry
  verification.
- Consume PMM, New Relic and Splunk telemetry where available.
- Identify meaningful trends in database and workload telemetry.
- Correlate telemetry with workload, deployment, assessment and
  lifecycle events.
- Clearly identify unavailable, unverified or stale information.
- Propose controlled platform actions through the existing deterministic
  control plane rather than executing infrastructure changes itself.

The AI Agent is complete for this phase when the React UI provides an
interactive AI Agent experience that produces evidence-backed
explanations from current platform context without inventing runtime
state.

### Phase 2 — Webhooks

Introduce a webhook event layer after the AI Agent context and
explanation flow is established.

The webhook layer will:

- Receive external and platform-generated events.
- Authenticate and validate incoming events.
- Normalize events into a common platform event model.
- Record events as evidence where appropriate.
- Route relevant events into platform context and AI Agent context.
- Support lifecycle, deployment, observability and assessment events.

Webhook events are an additional evidence and event source. They do not
replace authoritative Kubernetes, Docker, database or observability
runtime state.

### Phase 3 — Argo CD / GitOps

Introduce Argo CD and GitOps after the webhook event layer is stable.

The intended flow is:

Git Desired State
      ↓
   Argo CD
      ↓
Kubernetes Reconciliation
      ↓
 Runtime State
      ↓
Evidence / Status
      ↓
   AI Context

Argo CD provides desired-state reconciliation, synchronisation, health
and drift information. The AI Agent consumes that information for
explanation and correlation; it does not become the GitOps controller.

### Resulting Platform Direction

The resulting architecture separates responsibilities clearly:

AI AGENT
Operational intelligence and explanation
        ↓
WEBHOOK EVENT LAYER
External and platform event ingestion
        ↓
ARGO CD / GITOPS
Desired-state reconciliation
        ↓
PLATFORM CONTROL PLANE
Deterministic deployment and validation
        ↓
DATABASE / OBSERVABILITY RUNTIME
Authoritative operational state
        ↓
EVIDENCE
Proof of what occurred

Only after these phases should the platform expand the AI Database
Architect data-ingestion workflow with CSV, JSON/JSONL and database
dump sources.

The first AI-assisted database-design milestone remains:

> Provide source data, profile it, interactively describe database
> requirements, approve a database build contract, deploy the target
> database, load the data, reconcile the result and generate an
> evidence-backed architecture report.

------------------------------------------------------------------------

## Reference Application

The framework will include a lightweight reference application that
generates realistic business workloads against supported databases.

The reference application will provide:

-   Customer activity
-   Orders
-   Products
-   Inventory
-   Payments

The application is database agnostic and serves as the workload engine
for assessment, observability, recovery validation and future customer
experience monitoring.
