# What RunShore is

RunShore is an AI-assisted database assessment platform. One web console deploys, monitors, assesses and tears down production-style database clusters on local Kubernetes and on AWS, Azure and GCP. It also explains what it is doing: Ask AI answers from live platform state and from a reviewed set of documents, and LEARN teaches the technology underneath.

## What is supported

| Area | Supported in the main branch |
|---|---|
| Databases | MySQL (Percona XtraDB Cluster), PostgreSQL (CloudNativePG), MongoDB (Percona Server for MongoDB) |
| Monitoring tools | PMM (Percona Monitoring and Management), New Relic, Splunk |
| Environments (scopes) | Local Kubernetes (K3s with containerd), AWS EKS, Azure AKS, Google GKE |
| Host systems for the local scope | macOS (an Ubuntu 24.04 guest in Lima), Linux (Ubuntu or Debian, native), Windows 10 or 11 (WSL 2) |

Sybase, SQL Server and Amazon CloudWatch are not part of the main branch. They were kept on their own branches (`feature/sybase` and `feature/sql-server-kubernetes`) and a tag, and they have not been re-tested since the removal. Older notes in the repository may still mention them. Older notes may also describe a retired container-desktop setup; the K3s with containerd setup is the supported one.

## What it does

- **Deploy, validate, destroy.** The same three actions work for every database, tool and environment. Local environments add verify, shutdown and restart.
- **Prove the cloud is clean.** After a cloud destroy, a verification gate fails if anything billable remains.
- **Graceful shutdown.** Database operators are paused in order so a restart needs no crash recovery.
- **Assessments with evidence.** Workloads, point-in-time recovery, replication and failover scenarios run per database. Each result is stored as evidence.
- **Register with observability tools.** Each database can be registered with PMM, New Relic and Splunk from the UI.
- **Customer database integration.** Databases that a customer already owns can be connected read-only, discovered, assessed and monitored. RunShore never writes to them.
- **Ask AI.** A read-only assistant that labels every statement as observed, unverified or inferred and cites the file and lines it used.
- **LEARN.** Lessons with objectives, quizzes and exercises. The Operating systems area is written; other areas are planned.

## How it is built

React and Vite front end, a Node proxy, a Go (Gin) backend bound to localhost, and Bash, Terraform and Helm orchestration that the UI calls one action at a time. The scripts are the source of truth: the same scripts run from the UI or by hand. See `docs/engineering/PLATFORM_ARCHITECTURE.md`.

## What is proven and what is not

Status words used across the documents: COMPLETE (proven by evidence), IN PROGRESS, NOT STARTED, NEEDS VERIFICATION, NOT RUN. The clean-host install, the PostgreSQL deploy and the PostgreSQL recovery assessment are COMPLETE. MySQL, MongoDB, the three monitoring tools, registrations and the three cloud scopes are NOT RUN on the clean host. Code being present is not proof that it works. Read `docs/progress-and-status.md` and `docs/engineering/VALIDATION_EVIDENCE.md`.

## Where to start

- Install: `PRE_REQUISITES.md` and `docs/CLIENT_SETUP.md`
- Deploy a database or tool: `docs/deployment-guides/`
- Cloud scopes: `docs/deployment-guides/cloud-deployment.md`
- Register with PMM, New Relic or Splunk: `docs/registration/README.md`
- Recovery, replication and failover: `docs/operations/`
- Extend RunShore: `docs/extending/`
- Something failed: `docs/troubleshooting/known-failures.md`
- Terms: `docs/reference/glossary-and-faq.md`
