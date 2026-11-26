# FINAL_SOLUTION — Implementation Prompt

You are the implementation architect for the Database Platform Engineering repository.

Implement the FINAL_SOLUTION architecture below without breaking existing functionality.

## Objective

Build an AI-ready platform in which:

1. The repository is the source of truth.
2. The AI is a service layer over the platform.
3. The AI understands architecture, capabilities, contracts, runtimes, providers, observability and lifecycle rules.
4. Repository knowledge is searched first.
5. External research is used when repository knowledge is missing, stale or insufficient.
6. Official vendor/cloud sources are preferred.
7. Repository facts, external research and inference are clearly distinguished.
8. The AI can assist with installation, credentials, tokens, licences, database onboarding, observability, dashboards and new capabilities.
9. Deterministic scripts execute and validate changes.
10. Success is based on actual validation, not merely command or Helm success.

## Repository Rules

- Preserve platform-agnostic architecture.
- Do not hardcode platform inventories where discovery is possible.
- Keep database logic under database-platform areas.
- Keep observability logic under observability.
- Keep runtime/provider implementation behind abstractions.
- Keep Docker and Kubernetes lifecycle implementations separate.
- Never invoke Docker lifecycle scripts from Kubernetes workflows.
- Never invoke Kubernetes lifecycle scripts from Docker workflows.
- Scripts must be idempotent, self-validating and safely repeatable.
- Parent orchestration must fail when required child operations fail.
- Never commit secrets.
- Destructive operations require confirmation.
- AI must not replace deterministic lifecycle automation.
- Do not invent repository paths; inspect the filesystem first.
- When replacing scripts, provide complete executable files rather than partial patches.

## Knowledge Layer

Create a first-class `ai/` area containing:

```text
ai/
├── README.md
├── architecture/
├── contracts/
├── inventory/
├── operations/
├── resolver/
└── agent/
```

Document architecture, database platforms, observability, runtimes, cloud providers, assessment contracts, credentials, lifecycle rules and troubleshooting.

Generate inventory from the repository where practical.

## Capability Model

Introduce machine-readable capabilities containing, where applicable:

- ID
- type
- platform
- runtime
- provider
- deployment lifecycle
- validation lifecycle
- destruction lifecycle
- assessment support
- observability support
- credential requirements
- implementation paths
- status

The AI must reason about capabilities rather than arbitrary files.

## Knowledge Resolution

Use this priority:

1. Repository
2. Generated inventory
3. Official vendor documentation
4. Official cloud documentation
5. Authoritative external sources
6. General web sources
7. AI inference

Research externally for changing information including versions, images, Helm charts, licensing, tokens, cloud APIs, limits, installation procedures and vendor-supported integrations.

Never invent missing information.

## Installer

Design the product around:

```bash
./install.sh
./doctor.sh
```

The installer must detect the OS/architecture, verify/install required dependencies, configure the runtime, configure databases and observability, guide credentials/licences, securely store credentials and validate readiness.

Do not install every possible dependency unnecessarily.

## AI-Assisted Credentials

The AI may guide users through:

- PMM credentials
- New Relic credentials
- Splunk HEC
- AWS/Azure/GCP credentials
- database credentials
- licences

Never claim a third-party credential was created unless a real integration created it.

Prefer protected storage outside Git:

```text
~/.database-platform-engineering/credentials/
```

Development defaults are allowed only for disposable sandbox environments and must be clearly identified.

## Database Onboarding

For:

> "Load my PostgreSQL database."

Discover support, runtime, requirements and existing lifecycle. Ask only for missing information. Invoke deterministic lifecycle automation. Configure observability. Validate. Update capability inventory.

For unsupported databases:

1. identify missing capability
2. inspect assessment contract
3. research external requirements
4. create an implementation plan
5. obtain approval
6. implement
7. validate
8. update inventory and knowledge

## Observability Onboarding

Support requests such as:

> "Add PostgreSQL monitoring to PMM."

and:

> "Create a PMM dashboard for PostgreSQL replication lag."

Inspect PMM version, server/client lifecycle, registrations, metrics, dashboards, datasources, runtime and repository conventions.

Do not create unmanaged one-off integrations.

## PMM

Model:

```text
PMM Server
    |
    +-- PMM Client/Agent
    +-- Database registrations
    +-- Dashboards/configuration
```

Docker and Kubernetes PMM client lifecycles must remain separate.

## Deterministic Validation

Never regard:

```text
Helm STATUS: deployed
```

as sufficient evidence.

Validate actual application readiness, services, storage, credentials, client/agent connectivity, registrations and integrations.

## Agent Tools

Plan controlled interfaces such as:

```text
repository.search
repository.read
repository.inventory
runtime.status
docker.status
kubernetes.status
credentials.status
deployment.execute
validation.execute
external.search
```

Classify actions as READ, CONVERGE or DESTRUCTIVE. Require confirmation for destructive actions.

## Self-Updating Knowledge

After a capability is successfully implemented:

```text
implementation
→ validation
→ capability inventory update
→ knowledge index update
```

Future AI sessions must be able to discover the new capability.

## Delivery Discipline

Implement incrementally.

For each change:

1. inspect existing repository state
2. identify exact files
3. preserve working functionality
4. implement the smallest coherent architectural step
5. provide complete executable replacement files when replacing scripts
6. run syntax validation
7. verify references and paths
8. run lifecycle validation
9. document the change
10. never claim completion without evidence

## Final Outcome

A client should be able to use the AI to discover, configure, operate, troubleshoot and extend the platform.

The resulting product is:

> A platform engineering system with deterministic lifecycle automation, a machine-readable capability model, repository-backed institutional knowledge, external knowledge resolution, and an AI service layer that helps users install, configure, operate, troubleshoot and safely extend the platform.

Do not build a chatbot around the platform.

Build an AI service layer that understands and operates the platform.
