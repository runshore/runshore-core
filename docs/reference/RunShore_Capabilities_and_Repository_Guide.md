# RunShore — Capabilities and Repository Guide for the Documentation Author

13 Nov 2026

## About this brief

This brief gives a documentation author everything needed to write about RunShore without running it: what the product does, how it is built, what each root-level directory holds, and which claims are backed by evidence.

**Evidence basis.** Every statement comes from a read-only inspection of the repository `~/platforrm-db-ob-release_v1` on 3 Nov 2026. Nothing in the repository was changed, built, run or deployed. Secret files and environment values were not opened; only file names were listed.

**Status labels used throughout**

| Label | Meaning |
| --- | --- |
| VERIFIED | The results ledger or a test records it passing |
| IMPLEMENTED | Source code for it exists and is wired into the UI or API |
| PARTIAL | Code exists but is incomplete or limited to some databases or scopes |
| PLANNED | Mentioned in docs, comments or placeholders, but not built |
| UNVERIFIED | Not enough evidence either way |

**Naming.** The product is called RunShore, subtitled "AI Assisted Database Assessment Platform" (owner decision). The repository README, changelog and many documents still use the earlier name "Database Assessment Platform". The author should treat these as the same product.

## What RunShore is

RunShore is a single web console that deploys production-style database clusters, puts them under load, deliberately breaks and recovers them, and records the evidence of how each recovery went. It runs on the operator's own Mac and drives local Kubernetes (minikube) or real clusters on AWS, Azure and Google Cloud.

It combines four jobs in one tool:

- **Assessment.** Point-in-time recovery (PITR), failover and replication tests, each scored PASS or FAIL and timed.
- **Observability.** Deploys PMM, New Relic or Splunk and registers each database with it, with prebuilt workload and assessment dashboards.
- **Learning.** Every troubleshooting fix is written into a knowledge base that the built-in assistant searches.
- **Decision support.** A read-only AI assistant ("Ask AI") explains what happened, citing the evidence it read.

**Supported targets**

| Area | Supported |
| --- | --- |
| Databases | PostgreSQL (CloudNativePG operator), MySQL (Percona XtraDB Cluster), MongoDB (Percona Server for MongoDB replica set), SAP ASE / Sybase (single instance) |
| Scopes shown in the UI | Kubernetes (local minikube, running on Docker Desktop), AWS EKS, Azure AKS, Google GKE |
| Scopes kept in code | Other scopes exist in code but are out of scope for all documents (owner decision) |
| Observability | PMM, New Relic, Splunk; CloudWatch is AWS-only and not selectable in the UI |
| Stack | React + Vite, Node.js proxy, Go (Gin), Bash, Terraform, Helm, Kubernetes operators, Anthropic API |

**Audiences.** The owner positions RunShore as a portfolio piece for technical recruiters and SRE or platform hiring managers, and as a product for potential customers. The stated rule is that the UI must impress while staying honest: failures are shown, never hidden.

## Architecture at a glance

The UI never runs commands itself: each action is an API call, and the Go backend runs exactly one Bash script for it, logs the output and returns the result.

&#91;embedded content: RunShore architecture · request path from browser to cluster\]

The browser calls the Node proxy for most actions and the Go API directly for environment lifecycle, Ask AI and some status checks. The proxy also serves the two monitor pages, which read the cluster with read-only `kubectl`. Scripts are the source of truth for operations and can be run by hand with the same result. Each script picks its target from one variable, `SCOPE`, so the same script serves minikube, EKS, AKS and GKE.

### Platform lifecycle: Terraform and Kubernetes

Terraform only creates and removes the cluster and its cloud resources; every database and monitoring action runs inside the cluster through kubectl and Helm. The same flow runs on all three clouds through `platform/cloud/<aws|azure|gcp>/orchestrator/`. Local Kubernetes skips Terraform: minikube is started and stopped by `platform/local/minikube/`. No Ansible is used now that the VM scope is retired.

```mermaid
flowchart TB
  subgraph D["Deploy (steps 1-2)"]
    direction LR
    A["Cloud login<br/>ADMIN credentials, region"] --> B["Terraform apply<br/>init, validate, plan<br/>state in your bucket<br/>EKS, AKS or GKE"]
    B --> C["kubectl context<br/>from scopes.json<br/>API reachable check"]
    C --> H["Helm + operators<br/>CNPG, PXC, PSMDB<br/>PMM, Splunk, New Relic"]
  end
  D --> T["Steps 3-8 inside the cluster<br/>register, failover, replication,<br/>assessment, workload, unregister"]
  subgraph X["Destroy (step 9)"]
    direction LR
    E["Destroy tool + DB<br/>Helm uninstall<br/>LBs and disks freed"] --> F["Terraform destroy<br/>same state bucket<br/>cluster removal check"]
    F --> G["Sweep leftovers<br/>orphaned IAM roles<br/>backup buckets"]
    G --> K["Clean check<br/>check_&lt;cloud&gt;_clean.sh<br/>fails if billable left"]
  end
  T --> X
```

Destroy only counts as finished when the clean check passes, which proves nothing billable remains.

## Capabilities and features

RunShore's features fall into ten areas. Each lists what the user sees, where it lives in code, and its status.

### 1. Environment lifecycle (scopes)

One set of top-bar actions manages every environment the same way: DEPLOY, VALIDATE, VERIFY and DESTROY, plus SHUTDOWN and RESTART for local scopes. IMPLEMENTED.

- Cloud deploy builds the Kubernetes cluster with Terraform (`platform/cloud/<aws|azure|gcp>/`). Terraform state is meant to live in the client's own cloud account.
- Cloud destroy runs four steps: release Kubernetes-owned cloud resources, `terraform destroy`, sweep leftovers, then a verification gate that fails if anything billable remains (`tools/check_<aws|azure|gcp>_clean.sh`).
- SHUTDOWN pauses the database operators in order (PXC and PSMDB `spec.pause`, CNPG hibernation), so data is kept and restart needs no crash recovery.
- A local-capacity guard warns when too many databases or tools are deployed on minikube; the user can override it (`shared/config/local_capacity.json`, proxy route `/api/kubernetes/capacity`).
- Scope names map to Kubernetes contexts in one file, `shared/config/scopes.json`.

### 2. Database operations

The DATABASE panel offers DEPLOY, VALIDATE, DESTROY, RECOVER, ASSESSMENT (PITR), FAILOVER, DEPLOY REPLICA, START and STOP WORKLOAD, INSIGHTS and RUN DIAGNOSTICS (`ui/frontend/src/components/DatabaseOperationsPanel.jsx`). Which actions apply depends on the database; see the matrix below. IMPLEMENTED.

- RECOVER restarts a fully crashed cluster, for example bootstrapping a Galera (PXC) cluster from its most advanced node (`db-platform/<db>/deploy/kubernetes/recover_cluster.sh`).
- Sybase is greyed out on the cloud scopes and labelled "on request" because of SAP licensing.

### 3. Workloads

Each database has a load generator that runs inside the cluster: pgbench (PostgreSQL), a custom-built sysbench image (MySQL), YCSB (MongoDB) and batched isql inserts (Sybase). IMPLEMENTED.

- Workloads stop by themselves after `WORKLOAD_MAX_MINUTES`, default 60, set in ADMIN (0 means no limit).
- Workloads reconnect after a failover: PostgreSQL through the read-write service, MySQL through HAProxy, MongoDB through the replica-set URI.
- Failover and replication tests keep a running workload going (`scripts/runtime/stop_inflight.sh --keep-workload`). PITR, assessment and Reset Stack stop it.
- The backend refuses to start a second copy of a script already running and follows the first run instead (`ui/backend/execution/runner.go`, "dbplat-single-run").

### 4. Assessments and the results ledger

Every PITR, failover and replication run writes PASS or FAIL rows, timings and an evidence path to `runtime/results/results.jsonl`. Runs started while a workload was running are flagged in `runtime/results/under_load.jsonl`. VERIFIED (see Recorded results).

- SCOREBOARD shows the latest outcome per database and scope.
- TIMINGS shows pass rates, typical durations and trends, with "Last 30 days" and "All time" views and drill-down (`ui/frontend/src/components/ScoreboardTimings.jsx`, `ui/backend/routes/scoreboard_timings.go`). Runs under load are compared only with each other.

### 5. Insights

INSIGHTS summarises a workload run, including the dip and recovery across a failover, against a "normal" baseline, with charts in the ACTIVITY area (`ui/backend/routes/insights.go`, `InsightsView.jsx`). IMPLEMENTED. A fuller MySQL Workload Insights and Assessment Report, with its own stats sampler and PDF output, is PLANNED (work started 3 Nov 2026).

### 6. Monitoring windows

- **Operations Console.** A full-screen modal (`OperationsConsoleModal.jsx`) that frames the proxy page `/kubernetes-monitor`. It shows pods, cluster inventory, `kubectl top` metrics and events every 10 seconds, and pod logs (last 250 lines) every 15 seconds. All commands are read-only (`get`, `top`, `logs`). Polling pauses when the window is hidden. IMPLEMENTED for the Kubernetes, AWS, Azure and GCP scopes.
- **Workloads window.** A separate page (`ui/frontend/public/workload-monitor.html`) showing workload status, live throughput, chart, cluster members, the current primary, PostgreSQL replication lag, tests, Insights, pods and processes inside the cluster, Mac processes and the log. Refreshes every 10 seconds. IMPLEMENTED. Primary and lag for MySQL and MongoDB are PLANNED.
- **CONTAINERS and DIAGNOSTICS tabs** list running containers or pods and run diagnostic checks (`ContainersTab.jsx`, `DiagnosticsView.jsx`).

### 7. Observability

The OBSERVABILITY panel deploys, destroys, registers and unregisters PMM, New Relic and Splunk per database (`ObservabilityOperationsPanel.jsx`, `ui/backend/routes/registration.go`). Each tool ships with workload and assessment dashboards built per database. CONNECTION INFO links to them. IMPLEMENTED; details in the observability matrix.

### 8. Ask AI

A chat tab (`AskAiTab.jsx`) backed by an Anthropic tool-use loop in `ui/backend/ai/`. IMPLEMENTED.

- Nine read-only tools: connection state, observability registration, assessment state, workload state, replication state, resource stats, list evidence, read evidence, search runbooks (`ui/backend/ai/tools.go`).
- Evidence comes from directories listed in the Evidence Source Registry, `shared/config/evidence_sources.json`. The original file timestamps are the only chronology.
- Runbook search is keyword and heading search over a reviewed text bundle built from `knowledge/manifest.txt`. There is no vector database.
- Every answer labels statements as observed, stale or inferred, and tool output is treated as data, never instructions (`ui/backend/ai/prompt.go`).
- Optional web search and page reading are off by default (`AI_WEB_SEARCH=on`, `ui/backend/ai/websearch.go`).
- Chats are saved and can be reopened, renamed or deleted.
- The AI cannot run operations. A "contract approve" endpoint exists but returns "not yet implemented" (PLANNED).
- Clients supply their own Anthropic API key in ADMIN.

### 9. Admin, credentials and security

- ADMIN stores the credentials the user supplies (cloud keys, licences, API keys) in `shared/secrets/runtime/` with owner-only permissions. Secret values are never returned to the browser. IMPLEMENTED.
- The Go backend listens on loopback only and accepts browser calls only from the RunShore UI origins (`ui/backend/server_security.go`). There is no user login. IMPLEMENTED.
- Disk space indicator, Reset Stack and Connection info sit in the top bar.

### 10. Setup, release and quality

- `setup/setup.sh` and a Go terminal wizard (`setup/setup_wizard.go`, compiled to `bin/setup_tui`) detect the machine, check prerequisites and collect settings. IMPLEMENTED. Carrying settings over to a new release is a stated requirement but is not built: settings live in `shared/secrets/runtime/` inside the release folder, release packaging excludes that folder, and no setup or release script copies it forward (PLANNED).
- `scripts/install/install_prereqs_macos.sh` installs missing tools through Homebrew. Linux is in testing; Windows is planned for version 3.
- `scripts/ci/quality_gate.sh` checks for secrets, shell syntax, Go (gofmt, vet, test, build), frontend build and lint, and tidiness. IMPLEMENTED.
- `scripts/release/` packages and test-installs a release. The current changelog version is v2.5.17 (27 Oct 2026, `docs/CHANGELOG.md`).
- Argo CD bootstrap scripts exist (`argocd/`) but GitOps delivery is PLANNED.

## Database operations matrix

PostgreSQL, MySQL and MongoDB share the full set of operations; Sybase supports deploy, workload and PITR only. Scripts sit under `db-platform/<database>/<operation>/kubernetes/`.

| Operation | PostgreSQL | MySQL (PXC) | MongoDB | Sybase ASE |
| --- | --- | --- | --- | --- |
| Deploy, validate, destroy | `deploy/kubernetes/deploy.sh`, `validate.sh`, `destroy.sh` | same three scripts | same three scripts | same three scripts |
| Recover crashed cluster | `recover_cluster.sh` | `recover_cluster.sh` | `recover_cluster.sh` | `recover_cluster.sh` |
| Workload | pgbench, `workload/kubernetes/start.sh` | custom sysbench image, `workload/start.sh` + `workload/kubernetes/workload.yaml` | custom YCSB image, `workload/kubernetes/start.sh` | batches of 100 inserts through isql, `workload/kubernetes/start.sh` |
| Backup target | MinIO (local), S3, Azure, GCS | MinIO, S3, Azure, GCS | MinIO, S3, Azure, GCS (PBM) | Database and transaction-log dumps |
| PITR assessment | `pitr/kubernetes/run_pitr_demo.sh` | `pitr/kubernetes/run_pitr_demo.sh` | `pitr/kubernetes/run_pitr_demo.sh` | `assessment/kubernetes/run_assessment.sh` |
| Failover test | `failover/kubernetes/run_failover.sh` | `failover/kubernetes/run_failover.sh` | `failover/kubernetes/run_failover.sh` | Not supported |
| Replication test | `replication/kubernetes/run_replication.sh` | `replication/kubernetes/run_replication.sh` | `replication/kubernetes/run_replication.sh` | Not supported |
| Cloud scopes in UI | Yes | Yes | Yes | Greyed out, "on request" |

Each database folder also holds `metadata.yaml` (its capability declaration), `manifests/` (operator and cluster YAML), `runtime/evidence/` (per-run evidence).

Sybase needs an SAP ASE image the client builds from their own SAP installer (`db-platform/sybase/image/`, `docs/sybase-image.md`). RunShore does not ship or download SAP software. Sybase AlwaysOn and replication configuration folders exist but are not wired to UI tests (PLANNED or UNVERIFIED).

## Observability integration matrix

RunShore deploys each monitoring tool itself (PMM and Splunk run inside the cluster; New Relic uses the client's own New Relic account) and then registers or unregisters each database with it. Code lives under `observability/<tool>/` with `deploy/`, `registration/kubernetes/<database>/` and `dashboards/` subfolders.

| Tool | How it is deployed | How a database is connected | Databases (Kubernetes) | Dashboards |
| --- | --- | --- | --- | --- |
| PMM | Helm chart into the cluster (`observability/pmm/deploy/kubernetes/`) | `pmm-admin add` scripts per database (`register_cnpg_service.sh`, `register_pxc_service.sh`, `register_mongodb_replicaset.sh`) | PostgreSQL, MySQL, MongoDB. Not Sybase (PMM has no SAP ASE support) | Grafana JSON for platform overview, workload and assessment per database (`observability/pmm/dashboards/`) |
| New Relic | Kubernetes integration using the client's licence key | New Relic database integrations with a monitoring user created per database | PostgreSQL, MySQL, MongoDB, Sybase | Workload and assessment dashboards built by script, installed with a User API key entered in ADMIN |
| Splunk | Splunk Operator standalone instance in the cluster | Log forwarding to the HTTP Event Collector: OpenTelemetry Collector sidecar (MySQL), PSMDB native Fluent Bit sidecar (MongoDB), Fluent Bit DaemonSet (PostgreSQL), separate integration (Sybase) | PostgreSQL, MySQL, MongoDB, Sybase | Workload and assessment dashboards built by script (`observability/splunk/dashboards/`) |
| CloudWatch | AWS only (`observability/cloudwatch/`) | — | — | Not selectable in the UI (PARTIAL) |

Backend guards stop a tool being destroyed while databases are still registered, and stop registration when the database is not deployed (`observability_destroy_guard.go`, `registration_requires_database.go`).

The owner's setup rule is that every database is deployed with a monitoring tool, and MySQL is always paired with PMM.

## How the evidence was produced

Every scope was exercised with the same nine-step sequence, and each step was captured as screenshots and an execution log in the order it happened. Documents and slides should follow this sequence and keep the capture order.

1. **Deploy the platform**: the Kubernetes cluster for the scope (local minikube, AWS EKS, Azure AKS or GCP GKE).
2. **Deploy observability and the database**: the monitoring tool (PMM, New Relic or Splunk) and the database (PostgreSQL, MySQL or MongoDB).
3. **Register**: the database with each monitoring tool.
4. **Failover**: remove the primary and confirm the cluster elects a new one and keeps serving.
5. **Replication**: write on the primary and confirm the change on a replica.
6. **Assessment**: point-in-time recovery to a chosen moment, then check exactly which rows came back.
7. **Workload**: run the load generator and watch it in the monitoring tools.
8. **Unregister**: the database from each monitoring tool.
9. **Destroy**: the monitoring tools, the database and finally the platform, proving nothing billable is left.

**Where the evidence lives**: `docs/demos/story/kubernetes/`, one folder per chapter, local and cloud kept apart.

| Folder | Scope | Content |
| --- | --- | --- |
| `01-deploy-scope` | Local | Step 1 for minikube |
| `02-deploy-postgres` | Local | Steps 2 to 9 for PostgreSQL with PMM, New Relic and Splunk |
| `03-deploy_sybase` | Local | Deploy, Splunk and New Relic registration, workload, assessment, destroy (no failover or replication by design) |
| `04-deploy-mongodb` | Local | Steps 2 to 9 for MongoDB with all three tools |
| `05-deploy-mysql` | Local | Steps 2 to 9 for MySQL with all three tools |
| `06-destroy-scope` | Local | Step 9 for minikube |
| `07-deploy-aws` | AWS EKS | Steps 1 to 9 for PostgreSQL, MySQL and MongoDB with all three tools (58 screenshots) |
| `08-deploy-azure` | Azure AKS | Steps 1 to 9 for all three databases and tools (34 screenshots) |
| `09-gcp` | GCP GKE | Steps 1 to 9 for all three databases and tools (37 screenshots) |

**What the slides show.** The story folders hold every database with every tool on every cloud, as evidence. The recruiter slideshow (`docs/demos/story/slideshow-kubernetes/index.html`) shows one pairing per cloud, from deploy to destroy, in capture order: AWS EKS with PostgreSQL and New Relic, Azure AKS with MySQL and PMM, GCP GKE with MongoDB and Splunk. Every resource in a pairing (the cluster, the monitoring tool and the database) ends with its destroy step; the local chapter ends with a minikube shutdown. Some log files have misspelt names (`assessmemt-*`, `deploy-nysql`, `failover-mongob`, `newrelic-momgodb-*`, `destroy-newerelic`); keep the files as they are and show corrected labels.

## Recorded results

The latest run of every recorded test passed. Failover, replication and PITR have all passed on local Kubernetes and on AWS, Azure and GCP for PostgreSQL, MySQL and MongoDB; Sybase runs PITR only.

Counts below are overall run outcomes (PASS / FAIL) from `runtime/results/results.jsonl`, read on 3 Nov 2026. A dash means no run is recorded. The ledger files every failover and replication run under scope "kubernetes", including the cloud runs, so the Kubernetes column for those two tests includes the AWS, Azure and GCP runs listed in the next table.

| Database · test | Kubernetes (local) | AWS | Azure | GCP | Latest run |
| --- | --- | --- | --- | --- | --- |
| PostgreSQL · PITR | 15 / 0 | 6 / 0 | 2 / 0 | 2 / 0 | PASS, 2 Nov |
| PostgreSQL · Failover | 31 / 7 | — | — | — | PASS, 2 Nov |
| PostgreSQL · Replication | 21 / 2 | — | — | — | PASS, 2 Nov |
| MySQL · PITR | 31 / 7 | 4 / 0 | 4 / 0 | 4 / 0 | PASS, 28 Oct |
| MySQL · Failover | 24 / 14 | — | — | — | PASS, 2 Nov |
| MySQL · Replication | 24 / 0 | — | — | — | PASS, 2 Nov |
| MongoDB · PITR | 9 / 0 | 6 / 0 | 5 / 0 | 5 / 0 | PASS, 28 Oct |
| MongoDB · Failover | 13 / 5 | — | — | — | PASS, 28 Oct |
| MongoDB · Replication | 14 / 8 | — | — | — | PASS, 28 Oct |
| Sybase · PITR | 22 / 12 | — | — | — | PASS, 25 Oct |

**Cloud HA runs (27–28 Oct 2026).** Failover time is the ledger's duration for the run; replication time is how long a new row took to appear on a replica. Logs are in `docs/demos/story/kubernetes/07-deploy-aws`, `08-deploy-azure` and `09-gcp`; result files are under `runtime/failover/<database>/kubernetes/`.

| Database · test | AWS EKS | Azure AKS | GCP GKE |
| --- | --- | --- | --- |
| PostgreSQL · Failover | PASS, 48 s | PASS, 96 s | PASS, 40 s |
| PostgreSQL · Replication | PASS, seen on replica in 2 s | PASS, 0 s | PASS, 1 s |
| MySQL · Failover | PASS, 142 s | PASS, 72 s | PASS, 83 s |
| MySQL · Replication | PASS, replica threads running, test rows present | PASS | PASS |
| MongoDB · Failover | PASS, 60 s | PASS, 43 s | PASS, 41 s |
| MongoDB · Replication | PASS, 3 s, 3 of 3 members ready | PASS, 1 s | PASS, 1 s |

Each row in the ledger links to its evidence file, so every number above can be traced. Failures are kept in the ledger and in TIMINGS rather than removed, which matches the owner's "never hide failures" rule.

Two runs are flagged as started under load (`under_load.jsonl`), both MySQL on local Kubernetes.

**Evidence beyond the ledger**

- `runtime/failover/` (94 files) and `runtime/replication/` (798 files) hold per-run detail.
- `runtime/executions/` holds 1,372 execution logs, one per UI action.
- `docs/demos/story/kubernetes/` holds screenshots and logs per step: local scope, PostgreSQL, Sybase, MongoDB, MySQL, destroy, AWS, Azure and GCP (between 3 and 58 screenshots each).
- `docs/demos/story/mysql/wordpress/` holds one document for the WordPress-on-MySQL connectivity demo; the narrative index is `RunShore_WordPress_MySQL_Narrative_Index.docx` at the repository root.

## Root-level directory guide

Six directories carry the product: `ui/`, `platform/`, `db-platform/`, `observability/`, `shared/` and `scripts/`. The rest are support, evidence, knowledge or working material. The author should document the six product directories in depth and mention the others briefly or not at all.

### Product code

| Directory | What it holds | Key contents | Size |
| --- | --- | --- | --- |
| `ui/` | The application: web UI, Node proxy and Go API | `ui/frontend/src/` React app (`App.jsx`, about 36 components, 18 hooks, `context/` reducer state, `services/` API clients); `ui/frontend/src/server/proxy.js` Node gateway on port 9999 (1,840 lines, 30 routes incl. the Operations Console and Workloads window pages); `ui/frontend/public/` standalone monitor pages; `ui/backend/` Go/Gin API on port 8080 (`main.go`, `routes/` \~50 endpoints under `/api/v1`, `execution/` script runner, `ai/` Ask AI, `server_security.go`) | 138 MB, 7,650 files incl. node\_modules |
| `platform/` | Environment orchestration: everything below the databases | `cloud/aws/eks`, `cloud/azure/aks`, `cloud/gcp/gke` Terraform + per-cloud `orchestrator/`, `destroy/`, `validation/`; `local/minikube`; `kubernetes/` deploy, validate, destroy entry points; `lib/` shared checks (capacity, preflight, login, region); `capabilities/` declarations for AI, cloud, databases, observability; `demo-host/gcp` Terraform for a single GCP demo VM | 1.4 GB, mostly Terraform provider caches |
| `db-platform/` | One module per database, organised by operation | `postgres/`, `mysql/`, `mongodb/`, `sybase/`, each with `deploy/`, `workload/`, `pitr/`, `failover/`, `replication/`, `assessment/`, `backup/`, `manifests/`, `runtime/evidence/`, `metadata.yaml`; `common/` shared assessment, evidence and rendering helpers | 7.8 MB, 930 files |
| `observability/` | Monitoring tools and database registration | `pmm/`, `newrelic/`, `splunk/`, `cloudwatch/`, each with `deploy/`, `registration/<scope>/<database>/`, `dashboards/`, `evidence/`; Splunk has a per-database `*-splunk-integration/` folder | 4.1 MB, 306 files |
| `shared/` | Configuration and libraries every script uses | `config/scopes.json` (scope to Kubernetes context), `config/evidence_sources.json` (Ask AI evidence registry), `config/local_capacity.json`; `env/` per-tool settings; `lib/` and `bashlib/` shell functions; `bootstrap/` script loader; `secrets/runtime/` credentials store (git-ignored, never document its contents); `state/` run markers; `standards/repository_principles.md` | 6.1 MB |
| `scripts/` | Stack control, install, release and CI | `runtime/manage-stack.sh` (start, stop, status, reset the stack), `runtime/stop_inflight.sh`; `install/` prerequisite check and installers (macOS, Linux); `ci/quality_gate.sh`; `release/` packaging, install tests, workload image publishing, knowledge bundle build; plus older one-off migration and fix scripts at the top level | 892 KB, 54 files |

### Setup and tooling

| Directory | What it holds | Notes for the author |
| --- | --- | --- |
| `setup/` | First-run setup: `setup.sh`, Go terminal wizard (`setup.go`, `setup_wizard.go`), `platform_check.sh`, `inventory.sh`, plus Go tests | Document as the client's install path |
| `bin/` | `setup_tui`, the compiled setup wizard (12 MB binary) | Git-ignored build output |
| `tools/` | 104 operator utilities: cloud clean-checks (`check_<cloud>_clean.sh`), per-cloud orchestrators, database health checks, backend/frontend build, screenshot capture, Splunk search, repository audit | Useful for a "maintenance tools" appendix. Contains `secure.sh`, a private backup tool that must not be documented or shipped |
| `common/audit/` | Repository, runtime and Kubernetes audit collectors and an analyser | Internal; mention only as audit tooling |
| `argocd/` | Argo CD bootstrap and validation scripts | GitOps is PLANNED; describe as roadmap |

### AI and knowledge

| Directory | What it holds | Notes for the author |
| --- | --- | --- |
| `knowledge/` | about 260 reference files in 22 folders (architecture, runbooks, troubleshooting, API, cloud, database, observability, UI, ADRs, glossary) plus `manifest.txt`, the reviewed list bundled for Ask AI, and `CLAUDE.md`, an AI-assistant briefing | The richest source for an author. Git-ignored, and `CLAUDE.md` still describes retired scopes, so do not copy its scope list |
| `ai/` | Earlier read-only AI context suite (`agent/`), ADR Markdown (`md/`), Word reference documents (`doc/`), telemetry | ADRs 001–005 are worth citing. `ai/doc/` is git-ignored and includes a few personal, non-product files to exclude |
| `ai-agent-readonly-suite/` | README for the first AI context layer | Superseded by `ui/backend/ai/` |
| `rag/` | Empty placeholder folders (chunking, embeddings, vector-store, retrieval and others) | PLANNED; no RAG is implemented |

### Evidence, docs and runtime output

| Directory | What it holds | Notes for the author |
| --- | --- | --- |
| `docs/` | `CLIENT_SETUP.md`, `CHANGELOG.md`, `troubleshooting.md`, `architecture/`, `deployment-guides/`, `reference/` (executive brief, architecture guide, directory reference, validation report, project charter), `demos/` (234 MB of screenshots and logs), two Word document packs | Start here for existing prose. `runbooks/*.md` are empty files; `images/ui.png`, referenced by the README, is missing |
| `runtime/` | Generated output: `results/` ledger, `executions/` action logs, `failover/`, `replication/`, `evidence/`, `state/`, `logs/`, `images/` (a 474 MB saved image, git-ignored) | Source of every result claim; describe the layout, not the files |
| `logs/` | Latest frontend, Go, proxy and setup logs | Git-ignored |
| `backups/` | One pre-change backup of the Kubernetes monitor files (30 Oct) | Ignore |

### Working material to leave out

| Directory | What it holds |
| --- | --- |
| `patch_scripts/` | About 600 one-off patch and discovery scripts plus vendor installers and OS images (11 GB). Git-ignored |
| `software/` | Folder for the client-supplied Sybase image (empty here). Git-ignored |
| `src/` | Empty component folders left from an earlier layout |
| `.venv/`, `.backup/` | Python virtual environment and an old backup |

**Root files.** `README.md` (product overview, architecture diagram, quality gate, install), `README-INSTALL.txt` (install notes for the Kubernetes monitor update, despite its name), `README-RunShore-visual-update.txt` (UI theme change notes), two evidence books (`Kubernetes_Log_Evidence_Book.docx`, `RunShore_WordPress_MySQL_Narrative_Index.docx`) and their builder scripts, and three `runtime-release-*.log` files.

## Caveats and claims to avoid

The author should not write any of the following as fact without new evidence.

| Do not claim | What is actually true | Status |
| --- | --- | --- |
| SCOREBOARD and TIMINGS show cloud HA results under each cloud | Cloud failover and replication passed for all three databases on all three clouds, but the ledger records those runs as scope "kubernetes", so the UI shows them under local Kubernetes. Cite the story logs for cloud HA until the recording is fixed | Bug to fix |
| RunShore uses RAG or a vector database | `rag/` holds empty placeholders. Ask AI searches a reviewed text bundle by keyword | PLANNED |
| The AI can act on the platform | Ask AI is read-only by design; the contract-approval endpoint returns "not yet implemented" | Correct as read-only |
| Sybase has HA, failover or replication | Single instance; PITR only; greyed out on cloud scopes | Correct as limited |
| Multi-user or per-customer accounts | One owner; no login; backend bound to localhost. Customer credential partitions are designed, not built | PLANNED |
| CloudWatch is a fourth supported tool | AWS only, not selectable in the UI | PARTIAL |
| GitOps delivery with Argo CD | Bootstrap scripts only | PLANNED |
| Linux and Windows installs | Linux is in testing; Windows is planned for version 3. macOS is the supported host | PARTIAL |
| Any scope other than Kubernetes, AWS, Azure, GCP | Only Kubernetes (local), AWS, Azure and GCP are offered and documented | Do not reference |
| The Ask AI evidence registry is live | The backend was rebuilt on 2 Nov 2026 with the registry and the owner confirms it has been restarted on that build | IMPLEMENTED |

**Inconsistencies the author will meet**

- Two names: RunShore and "Database Assessment Platform". Older documents also say `platform-orchestration-next` (an earlier repository).
- `knowledge/CLAUDE.md` and some older documents describe six scopes. Only Kubernetes (local), AWS, Azure and GCP are documented.
- The repository name contains a typo (`platforrm`); the planned GitHub name is `kube-dbmon-platform`.
- Many component files have `.bak` copies beside them; they are backups, not features.

**Content to keep out of any published documentation**

- Anything under `shared/secrets/`, any `*.env` value, and `tools/secure.sh`.
- Personal files in `ai/doc/`, the owner's email, home paths and cloud account identifiers. Release bundles replace the email with "your\_email".

## Suggested documentation set

Seven documents would cover the three audiences without overlap. Existing material to start from is listed beside each.

| Document | Audience | Start from |
| --- | --- | --- |
| 1. Product overview (2 pages) | Recruiters, customers | `README.md`, `docs/reference/01_Executive_Technical_Brief.txt`, this brief |
| 2. Architecture guide | Engineers, hiring managers | `README.md` diagram, `docs/reference/02_System_Architecture_and_Repository_Guide.txt`, `knowledge/architecture/`, ADRs in `ai/md/` |
| 3. Repository guide | Maintainers, new engineers | Root-level directory guide above, `docs/reference/03_Repository_Directory_Reference.txt` |
| 4. Install and setup guide | Clients | `docs/CLIENT_SETUP.md`, root `README.md` Install section, `setup/` |
| 5. User guide (UI walkthrough) | Clients, demo viewers | Capabilities section above, screenshots in `docs/demos/story/` in capture order, structured by the nine-step sequence |
| 6. Assessment and evidence guide | SRE readers | Recorded results above, `docs/reference/04_Operational_Validation_and_Evidence_Report.txt`, `runtime/results/` |
| 7. Operations and troubleshooting | Operators, Ask AI | `docs/troubleshooting.md`, `knowledge/troubleshooting/`, `knowledge/runbooks/` (the two `docs/runbooks/` files are empty and need writing) |

The demo screenshots and logs were captured in chronological order, and any slideshow built from them should keep that order. Local (minikube) and cloud material are kept in separate folders and should stay separate in the documents.

## Owner decisions (3 Nov 2026)

| Question | Decision | What the author does |
| --- | --- | --- |
| Name on the cover | RunShore, with the subtitle "AI Assisted Database Assessment Platform" | Use that pairing on every cover and title page; treat "Database Assessment Platform" in older material as the same product |
| Cloud failover and replication | Done. Failover and replication passed for PostgreSQL, MySQL and MongoDB on AWS, Azure and GCP (27–28 Oct 2026) | Describe cloud HA as proven, citing the logs in docs/demos/story/kubernetes/07–09; present it in the nine-step order |
| Ask AI with the Evidence Source Registry | The backend has been restarted on the 2 Nov build, so the registry is live | Document Ask AI as reading evidence through the registry |
| Docker scope | Not referenced as a scope. Docker may be mentioned as the engine minikube runs on | Never present Docker as a deployment target; mention Docker Desktop only as minikube's runtime and as a prerequisite |
| Where documents are published | Both the GitHub repository and a Docs Pack folder | Write for both; the repository is not public yet, so do not link to it |
