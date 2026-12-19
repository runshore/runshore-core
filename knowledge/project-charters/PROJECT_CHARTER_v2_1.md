# PROJECT_CHARTER_v2_1.md

---

# Database Platform Engineering

## Project Charter

**Version:** 2.1

**Status:** Active Development

**Project:** Platform Orchestration Next

---

# 1. Vision

To build a modern, provider-agnostic Database Platform Engineering solution capable of deploying, managing, assessing and operating multiple database technologies across Local Docker and Cloud infrastructure through a single orchestration layer.

The platform will ultimately provide an AI-assisted operational experience powered by Retrieval-Augmented Generation (RAG) and Large Language Models (LLMs), enabling engineers to deploy infrastructure, analyse databases, troubleshoot issues and optimise applications using natural language.

---

# 2. Mission

Deliver a production-quality engineering platform that abstracts infrastructure complexity behind a unified orchestration engine.

The platform shall support:

- Local Docker
- Kubernetes
- AWS EKS
- Future cloud providers

without changing the operator workflow.

---

# 3. Current Milestone

The Local Docker implementation is considered the reference platform.

Completed capabilities include:

- Platform UI
- Unified repository
- Database lifecycle
- Observability lifecycle
- Registration framework
- Assessment framework
- Workload framework
- Platform shutdown
- Deployment logging
- Docker orchestration

Supported databases

- PostgreSQL
- MySQL
- MongoDB

Migration platform

- SAP ASE (Sybase)

Sybase remains supported solely for migration assessment and compatibility testing.

---

# 4. Guiding Principles

The platform shall be:

- Platform Agnostic
- Provider Agnostic
- Infrastructure as Code
- Idempotent
- Self-healing
- Deterministic
- Observable
- Modular
- AI Ready
- Cloud Ready

---

# 5. Architecture

```
                User Interface
                       │
                       ▼
            Platform Orchestrator
                       │
         Platform State Repository
                       │
        ┌──────────────┴──────────────┐
        │                             │
        ▼                             ▼
   Local Provider                Cloud Provider
      Docker                  Kubernetes / AWS
        │                             │
        ▼                             ▼
 Existing scripts             Existing scripts
```

The UI shall never call deployment scripts directly.

All deployment requests shall pass through the Platform Orchestrator.

---

# 6. Platform State

The Platform Orchestrator owns the platform state.

Example

```json
{
    "platformTarget":"docker",
    "platformType":"docker",
    "provider":"local",
    "state":"READY"
}
```

or

```json
{
    "platformTarget":"eks",
    "platformType":"eks",
    "provider":"cloud",
    "state":"READY"
}
```

Every component shall consume this state.

No component shall hardcode Docker, Kubernetes or AWS logic.

---

# 7. Deployment Model

The user selects a deployment target.

Examples

- Local Docker
- Kubernetes
- AWS EKS

Changing the target shall not perform deployment.

The selection updates the Platform State.

Subsequent deployment requests are routed automatically.

---

# 8. Deployment Review

Every deployment shall generate an Execution Plan before execution.

Example

```
Deploy PostgreSQL

Target

AWS EKS

Execution Plan

✓ Validate AWS

✓ Validate Terraform

✓ Validate Kubernetes

✓ Validate Storage

✓ Deploy CNPG

✓ Deploy PostgreSQL

Estimated Time

10 minutes
```

The operator must approve the Execution Plan before deployment begins.

---

# 9. Provider Abstraction

Providers encapsulate deployment-specific logic.

Examples

```
Docker

↓

deploy.sh
```

```
Kubernetes

↓

orchestrator_deploy_platform.sh
```

The UI remains unchanged regardless of provider.

---

# 10. Phase 2 Roadmap

## Phase 2A

Cloud Integration

Objectives

- Kubernetes
- AWS EKS
- Terraform
- Helm
- Storage
- Metrics
- Networking
- Security

---

## Phase 2B

Platform Orchestrator

Objectives

- Platform State
- Execution Plans
- Provider Selection
- Deployment Routing
- Activity Management
- Job Scheduling

---

## Phase 2C

RAG Platform

The platform shall expose structured engineering knowledge.

Knowledge sources include

- Deployment Plans
- Runbooks
- Assessments
- Validation Reports
- Logs
- Terraform
- Helm
- Kubernetes
- Docker
- SQL Metadata
- Documentation

---

## Phase 2D

LLM Operational Layer

The LLM shall orchestrate platform capabilities rather than execute arbitrary shell commands.

Examples

Deploy PostgreSQL.

Validate MongoDB.

Show assessment report.

Explain deployment failure.

Summarise workload.

Compare deployments.

Optimise SQL.

Analyse uploaded applications.

---

# 11. Capability Model

The platform exposes capabilities instead of scripts.

Examples

```
deploy_database()

destroy_database()

validate_database()

run_assessment()

start_workload()

stop_workload()

register_observability()

retrieve_logs()

execute_sql()

backup()

restore()

explain_query()
```

Providers implement capabilities.

The LLM consumes capabilities.

---

# 12. AI Architecture

The AI layer consists of

```
Platform UI

↓

Platform Orchestrator

↓

Capability API

↓

Database Providers

↓

Infrastructure Providers
```

The RAG indexes

- Documentation
- Deployment Plans
- Runtime Logs
- Validation Reports
- Database Metadata
- SQL
- Assessments
- Runbooks

The LLM becomes an operational assistant rather than a deployment engine.

---

# 13. Long-Term Vision

The platform evolves into an intelligent Database Platform Engineering solution capable of

- Deploying infrastructure
- Operating databases
- Running assessments
- Analysing SQL
- Understanding customer schemas
- Analysing applications
- Supporting migrations
- Performing troubleshooting
- Producing engineering recommendations

through a single orchestration platform backed by structured knowledge and AI-assisted operations.

---

# 14. Success Criteria

The project will be considered successful when a database engineer can:

- Select a deployment target.
- Review an execution plan.
- Approve deployment.
- Observe live execution.
- Run assessments.
- Analyse results.
- Ask the AI operational questions.
- Receive evidence-based recommendations.
- Perform the same workflow regardless of infrastructure provider.

---

**End of Project Charter v2.1**
