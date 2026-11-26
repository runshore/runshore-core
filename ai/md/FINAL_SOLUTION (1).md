# FINAL_SOLUTION — AI-Assisted Database Platform Engineering

## Vision

The Database Platform Engineering repository is a portable, platform-agnostic engineering product.

The repository remains the source of truth for architecture, capabilities, deployment contracts, assessment contracts, runtime/provider integrations, observability integrations, validation rules, lifecycle operations, and repository conventions.

An AI Agent sits above the platform as an AI service layer. The AI understands the platform, assists users, researches missing information, proposes extensions, and invokes approved deterministic platform capabilities.

## Architecture

```text
                         USER / CLIENT
                              |
                              v
                         AI AGENT
                              |
             +----------------+----------------+
             |                |                |
             v                v                v
       REPOSITORY         EXTERNAL          CURRENT
       KNOWLEDGE          RESEARCH          RUNTIME
             |                |                |
             +----------------+----------------+
                              |
                              v
                    CAPABILITY RESOLVER
                              |
                  +-----------+-----------+
                  |                       |
             EXISTING                NEW CAPABILITY
                  |                       |
                  v                       v
             CONFIGURE               PLAN + APPROVAL
                  |                       |
                  +-----------+-----------+
                              |
                              v
                       ORCHESTRATOR
                              |
             +----------------+----------------+
             |                |                |
           LOCAL             AWS          AZURE / GCP
             |                |                |
          Docker/K8s      EC2/EKS          Kubernetes
                              |
                              v
                         VALIDATION
                              |
                              v
                     CAPABILITY INVENTORY
                              |
                              v
                       KNOWLEDGE UPDATE
```

## Knowledge Resolution

The agent uses this order:

1. Repository source of truth
2. Generated repository inventory
3. Official vendor documentation
4. Official cloud/provider documentation
5. Authoritative external sources
6. General web sources
7. AI inference

External research is required when repository information is absent, stale, or insufficient, particularly for software versions, supported images, Helm charts, licensing, credentials/tokens, cloud APIs, provider limits, installation procedures, and vendor-supported integrations.

The agent must distinguish repository-derived information from external research and inference.

## Repository AI Knowledge Layer

```text
ai/
├── README.md
├── architecture/
│   ├── system.md
│   ├── repository.md
│   ├── runtime-model.md
│   ├── database-platforms.md
│   ├── observability.md
│   ├── cloud-providers.md
│   └── orchestration.md
├── contracts/
│   ├── assessment-contract.md
│   ├── platform-contract.md
│   ├── observability-contract.md
│   └── credential-contract.md
├── inventory/
│   ├── database-platforms.yaml
│   ├── observability.yaml
│   ├── runtimes.yaml
│   ├── providers.yaml
│   └── capabilities.yaml
├── operations/
│   ├── deployment-rules.md
│   ├── validation-rules.md
│   ├── destruction-rules.md
│   └── troubleshooting.md
├── resolver/
│   ├── repository.md
│   ├── external.md
│   └── authority.md
└── agent/
    ├── system-prompt.md
    ├── tools.md
    └── policies.md
```

The knowledge layer should be generated from the repository wherever practical so it does not become a conflicting second source of truth.

## Capability Model

The AI reasons about capabilities rather than arbitrary files.

Example:

```yaml
capability:
  id: postgresql-pitr
  type: database-assessment
  platform: postgres
  runtimes:
    - docker
    - kubernetes
  observability:
    - pmm
    - newrelic
  lifecycle:
    deploy: ...
    validate: ...
    destroy: ...
  assessment:
    contract: customer-order-assessment
```

Observability capabilities use the same model, for example `pmm-postgresql-dashboard`.

After successful implementation and validation, the capability inventory is updated.

## Installation

The eventual product distribution should support:

```bash
./install.sh
./doctor.sh
```

The installer should:

- detect OS and architecture
- verify/install only required prerequisites
- configure the selected runtime
- configure databases
- configure observability
- guide external credentials, tokens and licences
- securely store credentials
- validate the configuration
- produce a readiness report

The installer must not blindly install every possible dependency.

## Credential Onboarding

The AI may guide users through obtaining PMM credentials, New Relic credentials, Splunk HEC tokens, cloud credentials, database credentials and required licences.

The AI must never claim to have created a third-party credential unless a real connected integration performed that operation.

Credentials should preferably live outside Git, for example:

```text
~/.database-platform-engineering/
└── credentials/
    ├── pmm.env
    ├── newrelic.env
    ├── splunk.env
    └── cloud.env
```

Development-only database defaults may be supported and must be clearly labelled as sandbox credentials.

## Database Onboarding

A user can ask:

> "Load my PostgreSQL database."

The agent should discover existing support, determine runtime and required configuration, request only missing information, invoke the correct deterministic lifecycle, configure observability, validate the result, and update capability state.

For an unsupported database such as Oracle, the agent should identify the missing capability, inspect the common assessment contract, research current vendor/runtime/observability requirements, produce an implementation plan, obtain approval, implement using repository conventions, validate, and update inventory.

## Observability Onboarding

A user can ask:

> "Add PostgreSQL monitoring to PMM."

or:

> "Create a PMM dashboard for PostgreSQL replication lag."

The agent must inspect the current PMM version, server lifecycle, client/agent lifecycle, database registration, dashboards, metrics, datasources, runtime and repository conventions.

New dashboards/apps/integrations must extend the repository architecture rather than create unmanaged one-off artifacts.

## PMM Model

PMM must explicitly model:

```text
PMM Server
    |
    +-- PMM Client/Agent
    |
    +-- Database registrations
    |
    +-- Dashboards / observability configuration
```

Docker and Kubernetes PMM client lifecycles remain separate. A Kubernetes workflow must never invoke the Docker PMM client lifecycle.

## Deterministic Operations

- Deployment scripts are idempotent.
- Prerequisites are validated.
- Safe convergence is preferred.
- Validation verifies actual runtime state.
- Helm `STATUS: deployed` is not sufficient evidence of success.
- Credentials and integrations are tested.
- Parent orchestrators fail when required child operations fail.
- Destructive operations require confirmation.
- AI reasoning does not replace deterministic lifecycle automation.

## Agent Tools

The eventual controlled tool model includes:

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

Operations are classified as:

```text
READ
CONVERGE
DESTRUCTIVE
```

Destructive operations require confirmation.

## Example Client Requests

The agent should support conversations such as:

- "What platforms are supported?"
- "What can I deploy locally?"
- "Set up PMM."
- "Help me obtain/configure a Splunk HEC token."
- "Add this PostgreSQL database."
- "Create a PMM dashboard."
- "Add Oracle support."
- "Why did PMM deployment fail?"
- "What dependencies am I missing?"
- "Validate the observability stack."

## Core Principle

The final product is not a collection of scripts with a chatbot.

It is a platform engineering system with deterministic lifecycle automation, a machine-readable capability model, repository-backed institutional knowledge, external knowledge resolution, and an AI service layer that helps users install, configure, operate, troubleshoot, and safely extend the platform.

The AI must remain a service layer over the platform rather than becoming the architecture around which the platform is designed.
