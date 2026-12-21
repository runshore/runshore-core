# RunShore

> **RunShore 2** (version 2.0.0-dev): Customer Integration and the DEMO / LIVE design. RunShore 1 (the Platform) continues in its own repository.

**The AI-assisted Database Assessment Platform.** One UI to **deploy, monitor, assess and tear down** production-style database clusters across local and cloud environments: MySQL, PostgreSQL, MongoDB and SAP ASE (Sybase), on local K3s/containerd and cloud Kubernetes (AWS, Azure and GCP). It also explains what it is doing: Ask AI answers from live platform state, and LEARN teaches the technology underneath.

| | |
|---|---|
| **Databases** | MySQL (Percona XtraDB Cluster), PostgreSQL (CloudNativePG), MongoDB (Percona Server for MongoDB), SAP ASE / Sybase |
| **Environments** | Local Kubernetes (K3s/containerd) · AWS EKS · Azure AKS · Google GKE |
| **Observability** | PMM · New Relic · Splunk · CloudWatch (AWS only, experimental) |
| **Stack** | React + Vite · Node.js · Go (Gin) · Bash · Terraform · Helm · Kubernetes operators |
| **AI** | Read-only assistant (Anthropic API) that answers from live platform state, never from guesswork, and tutors the LEARN lessons |
| **Learning** | Structured lessons with quizzes and exercises; official documentation as the source |

---

## Before Installation

**Customers:** Read [PRE_REQUISITES.md](PRE_REQUISITES.md) before installing or updating RunShore.

---

## What it does

- **One control surface for every environment.** DEPLOY, VALIDATE and DESTROY work the same way whichever environment is selected. Local environments add VERIFY, SHUTDOWN and RESTART.
- **Cloud Audit.** On AWS, Azure and GCP, two read-only checks run without deploying anything: **Resource Inventory** lists the platform's cloud resources category by category, and **Cleanup Validation** confirms nothing is left behind.
- **Destroy proves the cloud is clean.** The sequence is the same on all three clouds:
  1. release Kubernetes-owned cloud resources (load balancers, disks);
  2. `terraform destroy`;
  3. sweep any leftovers;
  4. run a verification gate that **fails** if anything billable remains.
- **Graceful shutdown keeps the data.** Database operators are paused in order before the cluster stops (PXC/PSMDB `spec.pause`, CNPG hibernation). A restart therefore needs no crash recovery.
- **Recovery.** A one-click RECOVER handles a full Galera (PXC) cluster crash. It bootstraps from the most advanced node and reports the result.
- **Assessments with evidence.** Workloads, point-in-time recovery and replication scenarios run per database, and every result is backed by stored evidence.
- **Observability registration.** Each database can be registered with PMM, New Relic and Splunk from the UI. Health is shown per container and per pod.
- **Credentials handled safely.** An ADMIN panel stores the credentials you supply (cloud keys, licences) with owner-only permissions, and secret values are never returned to the browser. The backend accepts connections only from this machine and only from the platform UI.
- **Ask AI.** The assistant answers from deterministic, read-only tools: connection state, registration status, assessment evidence. It labels every statement as observed, unverified or inferred, and it cannot run operations or reveal credentials. Web search is optional and limited to an allowed list of sites, mostly the products' own documentation. Search is keyword plus meaning (hybrid) when the optional embedding service (TEI) is on, and keyword only when it is off; the Ask AI tab shows which, and answers cite the file, heading and lines they came from. See `docs/ask-ai-search.md`.
- **LEARN.** Lessons in seven areas, from the macOS and Linux command line to databases, observability and RunShore itself. Each lesson has objectives, original examples, links to the owner's official documentation, a quiz, and exercises that Ask AI marks. A macOS / Linux / Compare switch changes the examples. The Operating systems area is written (10 lessons); the other areas are listed as planned. The Library view keeps every fix, incident and guide recorded while building the platform.

## Architecture

```mermaid
flowchart LR
    U[Browser<br/>React + Vite :5173] -->|actions, status| B
    U -->|stack controls| P[Node proxy :9999]
    P --> B[Go / Gin backend :8080<br/>localhost only]
    B --> R[Execution runner<br/>logged, one action at a time]
    B --> AI[Ask AI<br/>read-only tools]
    B --> L[LEARN<br/>lessons · progress]
    AI -. tutor mode .-> L
    R --> S[Bash orchestration<br/>platform/ · db-platform/ · observability/]
    S --> K[K3s + containerd]
    S --> T[Terraform]
    T --> EKS[AWS EKS]
    T --> AKS[Azure AKS]
    T --> GKE[Google GKE]
    S --> O[Operators: PXC · CNPG · PSMDB<br/>+ SAP ASE]
    S --> M[PMM · New Relic · Splunk]
```

- **The UI never runs commands itself.** Every action is a backend API call. The backend runs one orchestration script per action, records its output and returns the result.
- **Scripts are the source of truth for operations.** The same scripts run from the UI or by hand.
- **Each environment has its own orchestrator** (`platform/cloud/<aws|azure|gcp>/orchestrator/`). Every orchestrator implements the same contract, and the quality gate checks that.

## Engineering decisions

| Decision | Why |
|---|---|
| Scripts behind a Go API, not logic in the UI | Operations stay testable and runnable without the UI; the UI stays thin |
| Destroy ends in a verification gate | "terraform destroy succeeded" is not proof; orphaned load balancers and disks cost money |
| Pause operators instead of stopping containers | An abrupt stop of a Galera cluster is a full-cluster crash; an ordered pause is not |
| One rule for all clouds, one rule for all databases | A change to one environment or database is applied to all, with exemptions written down (e.g. PMM does not support SAP ASE) |
| Backend bound to localhost, strict CORS | The API can deploy and destroy infrastructure; nothing else on the network or in the browser may call it |
| AI is read-only and must cite its source | An assistant that guesses about live infrastructure is worse than none |
| Lessons cite the owner's documentation; marking notes stay on the server | A tutor that invents sources teaches the wrong thing; a browser that holds the answers is not a test |
| Secrets come from one place and never appear on a host command line | Anything in a command's arguments is visible to every user of the machine |

## Quality gate

`scripts/ci/quality_gate.sh` runs before every release:

1. **Secrets:** no credentials in tracked files.
2. **Shell:** syntax and lint for every script.
3. **Go:** `gofmt`, `go vet`, `go test`, build.
4. **Frontend:** build plus a lint baseline.
5. **Tidiness:** no stray or legacy files.
6. **Cloud parity:** every cloud implements the same orchestrator, destroy and verification contract.

A **release proof** copies the repository without development tooling, rebuilds and retests it there, then scans for secrets and personal paths before packaging. Tags record the SHA-256 of the proven package.

## Install and run

RunShore uses one local Kubernetes runtime across all three customer platforms:
**K3s + containerd on Ubuntu 24.04**. macOS runs that Ubuntu guest in Lima;
Linux runs it natively; Windows runs it in WSL 2. Docker Desktop and Minikube
are not installed by the customer setup. Terraform and the AWS, Azure and GCP
CLIs are installed by default so every cloud scope is available.

### macOS

1. Install Homebrew from <https://brew.sh> if it is not already installed.
2. Unpack the release on the Mac and enter the release directory.
3. Run the common entry point:

       bash setup/setup.sh

The bootstrap installs Lima through Homebrew if needed, creates or reuses the
`runshore-linux` Ubuntu 24.04 VM, and runs the shared Linux setup inside it.
The VM has **no macOS filesystem mounts**; only ports 5173, 9999 and 8080 are
forwarded to the Mac. The browser stays on macOS. Existing VMs are not resized
or reconfigured automatically.

### Linux (Ubuntu / Debian)

Unpack the release, enter its directory and run:

    bash setup/setup.sh

The default customer profile installs the RunShore source runtime (Go, Node.js
and npm), local K3s/containerd, kubectl, Helm and platform utilities. The
installer requires systemd and sudo access. Run the following after setup; it
must end with `RESULT: PASS`:

    bash scripts/install/linux_host.sh validate

### Windows 10/11 (WSL 2)

1. Run `scripts/install/windows/prepare_windows_host.ps1` from an elevated
   PowerShell. It enables WSL 2, installs the Ubuntu version in
   `scripts/install/versions.env`, enables systemd and configures WSL memory.
2. Open the created Ubuntu distribution and unpack the release inside Linux
   (not under `/mnt/c`).
3. Run `bash setup/setup.sh`, then
   `bash scripts/install/linux_host.sh validate`.

### Optional profiles

The default install includes Terraform and the AWS, Azure and GCP CLIs, so a
cloud scope can be selected at any time. PostgreSQL,
MySQL, MongoDB and Java clients can be installed separately with
`bash scripts/install/install_prereqs_linux.sh --only clients`. Script
utilities are included in the default profile. A browser is not installed on
Linux: use the browser on the Mac, Windows host or Linux desktop.

RunShore starts the application as part of `bash setup/setup.sh`; the lower-level
`bash scripts/runtime/manage-stack.sh full` command is for development and
manual rebuilds. No credentials are included in a release. Credentials you
enter are stored locally in `shared/secrets/runtime/` (git-ignored,
owner-only permissions); templates are provided as `*.example` files. Ask AI
and the LEARN tutor need your own Anthropic API key, entered under ADMIN.

Every database is deployed with a monitoring tool (PMM, New Relic or Splunk);
setup will not continue without one. MySQL is always deployed with PMM.
Sybase needs the SAP ASE image (`sybase-ase-installed`), which is not included:
see `docs/sybase-image.md` for where to get the SAP installer and how to build it.

Full client setup guide (accounts, every setting, cloud quotas, costs):
**docs/CLIENT_SETUP.md**

## Repository layout

| Path | Contents |
|---|---|
| `ui/frontend` | React UI and the Node proxy |
| `ui/backend` | Go API, execution runner, Ask AI tools, LEARN |
| `platform/` | Environment orchestration (local and cloud), Terraform |
| `db-platform/` | Per-database deploy, recovery, backup and assessment scripts |
| `observability/` | PMM, New Relic, Splunk (and CloudWatch) deploy and registration |
| `learning/` | LEARN lessons and curriculum (format: `learning/README.md`) |
| `knowledge/` | The reviewed list of files Ask AI and release bundles may use |
| `scripts/` | Stack control, installers, quality gate, release |
| `setup/` | Guided first-time setup |
| `tools/` | Read-only check and support scripts |
| `shared/` | Shared environment defaults and the local secrets store |
| `docs/` | Client setup, architecture, runbooks, troubleshooting, changelog |

## Known limitations

- **Single owner.** Credentials belong to one owner, the platform operator. Per-customer partitions are designed but not built.
- **Credential files.** Some scripts still read credentials from their own environment files. These are being consolidated into the ADMIN store, which the backend will pass to each script it runs.
- **CloudWatch** works on AWS only and is experimental.
- **LEARN** has lessons for the Operating systems area only; the other six areas are listed as planned.
- **AI provider.** Ask AI uses the Anthropic API only. A second provider is planned.
- **SAP ASE.** The sa password is kept off the host command line, but `isql` inside the container still receives it as an argument.
- **The Splunk licence upload** applies to Kubernetes deployments. Docker Splunk runs on the trial licence.
- **PMM** does not support SAP ASE.
- **Legacy Docker RESTART** automates Docker Desktop on macOS only; Docker is not installed by the customer setup.

## Roadmap

1. Credentials passed to each script by the backend from one store, for every environment.
2. The ADMIN panel filtered by environment, database and observability tool, with how-to guidance per credential (also available to Ask AI).
3. Customer-owned credential partitions in the same store (commercial V2).
4. CloudWatch as a full fourth observability tool.
5. LEARN lessons for the remaining areas: programming, containers, cloud engineering, databases, observability and RunShore engineering.
6. A second AI provider, selectable under ADMIN.
7. Webhook-triggered quality gate, then GitOps delivery with Argo CD.

## Documentation

| Document | For |
|---|---|
| `docs/CLIENT_SETUP.md` | Accounts, every setting, cloud quotas and costs |
| `docs/architecture/platform-architecture.md` | How the parts fit together |
| `docs/runbooks/` | Disaster recovery and platform rebuild |
| `docs/troubleshooting.md` | Known failures and their fixes |
| `docs/sybase-image.md` | Building the SAP ASE image |
| `docs/CHANGELOG.md` | Every release |
| `learning/README.md` | Writing LEARN lessons |

## Licence and author

Copyright (c) 2026 RunShore. All rights reserved. RunShore is published so that it can be read and evaluated; no licence is granted to copy, modify, distribute or use it without written permission. See `LICENSE`. Third-party software keeps its own licence and terms: see `THIRD_PARTY_NOTICES.md`. Contact: runshore.co.uk
