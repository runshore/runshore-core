# Database Assessment Platform - Local Assessment Sandbox

## Overview

The Database Assessment Platform provides a local sandbox for evaluating database platforms, observability tooling, backup and recovery workflows, and Point-in-Time Recovery (PITR) assessments.

Phase 1 focuses exclusively on local execution using Docker and Kubernetes.

The objective is to prove the assessment framework before expanding into cloud orchestration.

---

# Phase 1 Objective

The immediate goal is to complete the Local Assessment Sandbox.

Success is defined by demonstrating repeatable:

* Deployment
* Validation
* Assessment Execution
* Recovery
* Observability
* Evidence Generation
* Environment Destruction

using local resources only.

---

# Phase 1 Scope

## Deployment Targets

* Docker
* Kubernetes

## Database Platforms

* PostgreSQL
* MySQL
* MongoDB
* Sybase

## Observability Platforms

* PMM3
* New Relic

## Assessments

* Customer Order PITR

---

# Architecture

The platform consists of three major domains.

## Infrastructure

Provides deployment targets.

Examples:

* Docker
* Kubernetes

## Database Platforms

Provides:

* Deployment
* Validation
* Backup
* Restore
* PITR
* Assessments
* Reporting

Supported Platforms:

* PostgreSQL
* MySQL
* MongoDB
* Sybase

## Observability

Provides:

* PMM3
* New Relic

Capabilities:

* Runtime Control
* Database Registration
* Advanced Analytics
* Evidence Collection

---

# Sandbox Lifecycle

Every component follows a common lifecycle:

```text
Deploy
Validate
Operate
Destroy
```

The platform workflow is:

```text
Deploy Sandbox
        ↓
Deploy Database
        ↓
Deploy Observability
        ↓
Register Database
        ↓
Run Assessment
        ↓
Generate Evidence
        ↓
Review Results
        ↓
Destroy Environment
```

---

# Customer Order PITR Assessment

The Customer Order PITR assessment provides a platform-independent recovery validation workflow.

Assessment sequence:

```text
Schema Deployment
        ↓
Seed Data
        ↓
Full Backup
        ↓
PITR Marker (Order 9999)
        ↓
Transaction Activity
        ↓
Post-PITR Activity (Order 10000)
        ↓
Failure
        ↓
Restore
        ↓
PITR Recovery
        ↓
Validation
        ↓
Evidence
```

Success Criteria:

```text
Orders 5001, 5002, 5003 exist
Order 9999 exists

Order 10000 does NOT exist
```

This assessment contract is identical across:

* PostgreSQL
* MySQL
* MongoDB
* Sybase

---

# Phase 1 Exit Criteria

Phase 1 is complete when:

* PostgreSQL assessment is operational
* MySQL assessment is operational
* MongoDB assessment is operational
* Sybase assessment is operational
* PMM3 integration is operational
* New Relic integration is operational
* Customer Order PITR executes successfully across all supported platforms
* Evidence is generated consistently across all supported platforms
* Deploy, Validate, Assess, Report, and Destroy workflows are repeatable

---

# Decision Rule

When evaluating new work:

```text
Does this help complete the sandbox?
```

If the answer is:

```text
Yes
```

it belongs in Phase 1.

If the answer is:

```text
No
```

capture it in the roadmap and continue focusing on sandbox completion.

---

# Deferred Until Phase 2

The following capabilities are intentionally out of scope for Phase 1:

* AWS EC2
* AWS EKS
* Azure
* Google Cloud
* Deployment Wizard
* Generated State Engine
* Resource Planner
* Multi-Cloud Placement
* Infrastructure Abstraction Layer
* Cross-Platform Deployment Topology Management

These capabilities will be evaluated after the local sandbox model has been proven.

---

# Next Steps

Complete the Local Assessment Sandbox.

Focus on:

* Database onboarding
* Observability onboarding
* Assessment execution
* Evidence generation
* Repeatable operator workflows

Expand to cloud deployment models only after the sandbox workflow is fully validated.

