# Platform architecture

How RunShore is put together: the parts, how they talk to each other, where each runs and where the boundaries are.
Written 2026-12-26 at commit `758eaefc`. It is built from the repository's own layout, README and commit history.
Behaviour that was not exercised in this programme is marked. For file-level detail see `REPOSITORY_STRUCTURE.md`;
for the evidence behind "works" statements see `VALIDATION_EVIDENCE.md`.

## What the product is

RunShore is an AI-assisted database assessment platform. One UI deploys, monitors, assesses and tears down
production-style database clusters on local Kubernetes and on AWS, Azure and GCP. Version `2.0.0-dev` (RunShore 2:
customer integration and the DEMO / LIVE design).

Supported in `main`: **MySQL** (Percona XtraDB Cluster), **PostgreSQL** (CloudNativePG) and **MongoDB** (Percona
Server for MongoDB). **Sybase, SQL Server and CloudWatch are not part of `main`** (see
`DECISION_RECORD_SYBASE_SQLSERVER_OUT_OF_MAIN.md` and `REFACTORING_PROGRESS.md`).

## Components

```mermaid
flowchart LR
    U[Browser<br/>React + Vite :5173] -->|actions, status| B
    U -->|stack controls| P[Node proxy :9999]
    P --> B[Go / Gin backend :8080<br/>localhost only]
    B --> R[Execution runner<br/>logged, one action at a time]
    B --> AI[Ask AI<br/>read-only tools]
    B --> L[LEARN<br/>lessons, progress]
    AI --> K[Knowledge corpus<br/>keyword + vector search]
    K -.-> E[Embedding service TEI<br/>local cluster, port 18080 forward]
    R --> S[Bash orchestration<br/>platform/ db-platform/ observability/]
    S --> K3[K3s + containerd]
    S --> T[Terraform]
    T --> EKS[AWS EKS]
    T --> AKS[Azure AKS]
    T --> GKE[Google GKE]
    S --> O[Operators: PXC, CNPG, PSMDB]
    S --> M[PMM, New Relic, Splunk]
```

| Part | Where | Language | Role |
|---|---|---|---|
| Frontend | `ui/frontend` (115 files under `src`) | React, Vite | The single control surface. Never runs commands itself. |
| Node proxy | `ui/` (port 9999) | Node.js | Stack controls (start, stop, status). |
| Backend API | `ui/backend` (235 Go files) | Go (Gin), port 8080, localhost only | Every action is an API call. Packages: `routes` (108 files), `ai` (67), `platform` (16), `execution` (14), `scope` (13), `lifecycle` (5), `state` (3), `model` (2), plus `main.go` and `server_security.go`. |
| Execution runner | `ui/backend/execution` | Go | Runs one orchestration script per action, one at a time, logs the output, wraps Kubernetes actions in a cluster pre-flight check. |
| Orchestration | `platform/`, `db-platform/`, `observability/` | Bash, Terraform, Helm, some Python | The operations themselves. The same scripts run from the UI or by hand. |
| Ask AI | `ui/backend/ai`, `ai/`, `knowledge/` | Go, Bash | Read-only assistant over a reviewed knowledge corpus and live platform state. |
| LEARN | `learning/`, `ui/backend/ai` | Markdown, Go | Lessons with objectives, quizzes and exercises; marking notes stay on the server. |
| Setup and installers | `setup/`, `scripts/install/` | Go, Bash, PowerShell | Guided first-time setup and prerequisite installers (Linux, macOS via Lima, Windows via WSL 2). |
| Stack control | `scripts/runtime/manage-stack.sh` | Bash | `start`, `stop`, `shutdown`, `reset`, `status`, `full`; boot service `runshore-stack.service`. |

Ports: frontend 5173, Node proxy 9999, backend 8080. The embedding service is reached through a port-forward on
18080 when search by meaning is switched on.

## Environments

| Environment | Runtime | Notes |
|---|---|---|
| Local | K3s with containerd on Ubuntu 24.04 | macOS runs that Ubuntu guest in Lima, Linux runs it natively, Windows runs it in WSL 2. Docker Desktop and Minikube are not installed by the customer setup. |
| AWS | EKS through Terraform | `platform/cloud/aws` |
| Azure | AKS through Terraform | `platform/cloud/azure` |
| GCP | GKE through Terraform | `platform/cloud/gcp` |

Each cloud has its own orchestrator and every orchestrator implements the same contract: deploy, validate, destroy
and a final verification gate that fails if anything billable remains. The release quality gate checks that the
three clouds stay in step (cloud parity). The standing rule is that a change to one cloud or one database is applied
to all, with exemptions written down.

## Databases and observability

| Area | Contents |
|---|---|
| `db-platform/mysql` | 35 scripts: deploy, workload, backup, PITR, assessment (Percona XtraDB Cluster) |
| `db-platform/postgres` | 59 scripts: deploy, workload, backup, restore, PITR, validation (CloudNativePG) |
| `db-platform/mongodb` | 21 scripts: deploy, workload, backup, assessment (Percona Server for MongoDB) |
| `db-platform/common` | Shared assessment engine and syntax and execution helpers |
| `observability/pmm` | Percona Monitoring and Management registration and dashboards |
| `observability/newrelic` | New Relic deploy and registration |
| `observability/splunk` | Splunk deploy, registration and dashboards |

Graceful shutdown pauses the database operators in order (PXC and PSMDB `spec.pause`, CNPG hibernation) so a restart
needs no crash recovery. A one-click RECOVER handles a full Galera crash. These behaviours are described by the
README and the scripts; they were not re-run in this programme.

## Ask AI and the knowledge corpus

- **Read-only by design.** Ask AI uses a closed set of read-only tools; an untrusted-text marker and tests cover
  prompt injection (r5 phase 7). It labels statements as observed, unverified or inferred.
- **Corpus boundary.** Only reviewed sources under `knowledge/` ship. A release check rejects dev-only commands,
  personal paths and LAN addresses (`scripts/release/check_corpus_boundary.py`).
- **Release builds its own index.** The release builds the vector index from the staged corpus and verifies it, so a
  stale or foreign index cannot ship (r5 phase 3).
- **Search by meaning is optional.** Retrieval is hybrid (keyword plus vector) with keyword fallback and a pinned
  model. The embedding service (TEI) runs in the local cluster in the `runshore-ai` namespace; calls have a 3 second
  timeout and a circuit breaker. `scripts/maintenance/tei_control.sh` switches it on and off and refuses cloud
  contexts. `manage-stack.sh stop` also stops a leftover TEI port-forward.
- **Citations.** Answers carry structured citations (file, heading, line range) and a weak-evidence rule.

## Trust boundaries and controls

| Boundary | Control in the code | Assessed? |
|---|---|---|
| Browser to backend | Backend bound to localhost, strict CORS (`server_security.go`) | Tests exist; not independently assessed |
| UI to infrastructure | UI never runs commands; actions go through the logged execution runner | By design |
| Secrets | One local store under `shared/secrets/` (values git-ignored); values not returned to the browser | Partly (SEC-002, SEC-011) |
| Installers (run as root) | Go, Node, kubectl, Helm, AWS CLI and MongoDB tools are verified before use; k3s uses its own hash check | See the register (SEC-001, 007, 008, 016) |
| Ask AI | Read-only tool set, untrusted-text marker, bearer tokens redacted | Safety tests in r5 |
| TLS per boundary | Not assessed | NOT STARTED (SEC-015) |

This table is a map, not a security claim. See `SECURITY_REMEDIATION_REGISTER.md` for findings and residual risk.

## Release and runtime state

- `scripts/ci/quality_gate.sh`: secrets, shell, Go, frontend, tidiness and cloud parity.
- `scripts/release/`: package, knowledge bundle, RAG index build, publish workload images, install test.
- `docs/architecture/runtime-state.md` describes runtime state files.

## Known gaps in this document and the repository

- `docs/architecture/platform-architecture.md` is **empty** (0 lines) although the README refers to it. This document
  covers that gap; the empty file should be removed or replaced by a link.
- Per-script behaviour was not read line by line; see `SCRIPT_INVENTORY.md` for how scripts were classified.
- No cloud account was used in this programme, so cloud deploy, destroy and the verification gate are NOT RUN here.
- Database login from the stack to a real database was not tested (no database pods were deployed).
