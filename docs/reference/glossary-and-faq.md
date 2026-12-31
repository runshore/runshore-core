# Glossary and FAQ

## Glossary

### Platform and environments

| Term | Meaning |
|---|---|
| Scope | The environment an action targets: local Kubernetes, AWS, Azure or GCP. Scripts receive it as `SCOPE` |
| Platform Operations / Customer Integration / Demonstration | The three operating contexts (internal ids `build`, `observe`) |
| K3s, containerd | The small Kubernetes and container runtime used for the local scope |
| Lima, WSL 2 | How the Ubuntu environment runs on macOS and Windows |
| Operator | Software that runs a database on Kubernetes: Percona XtraDB Cluster operator (MySQL), CloudNativePG (PostgreSQL), Percona Server for MongoDB operator |
| PXC / CNPG / PSMDB | Short names for those three operators and their clusters |

### Backup, recovery and logs

| Term | Meaning |
|---|---|
| PITR | Point-in-time recovery: restoring to an exact moment using a backup plus archived logs |
| Barman Cloud | The backup tool CloudNativePG uses to archive backups and write-ahead logs |
| PBM | Percona Backup for MongoDB |
| WAL, binlog, oplog | The write-ahead log (PostgreSQL), binary log (MySQL) and operations log (MongoDB) used for replication and PITR |
| MinIO | An S3-compatible object store used for local backups |
| Evidence | Saved results (logs, scorecards, samples) that back every assessment claim |
| Verification gate | The final destroy step that fails if anything billable remains in the cloud |

### Monitoring tools

| Term | Meaning |
|---|---|
| PMM | Percona Monitoring and Management, a database metrics tool |
| New Relic, Splunk | Commercial observability tools RunShore can register databases with; Splunk collects logs through its HTTP event collector (HEC) |
| Registration | Connecting a database to a monitoring tool. "Registered" means the registration exists; "validated" means data arrives |

### Ask AI

| Term | Meaning |
|---|---|
| TEI | Text Embeddings Inference, the optional service behind meaning search |
| RAG | Retrieval-augmented generation: Ask AI retrieves documents before answering |
| Corpus, manifest | The reviewed documents Ask AI may search, and the allowlist file that names them |
| Status words | COMPLETE, IN PROGRESS, NOT STARTED, NEEDS VERIFICATION, NOT RUN |

## FAQ

**Which databases does RunShore support?** MySQL (Percona XtraDB Cluster), PostgreSQL (CloudNativePG) and MongoDB (Percona Server for MongoDB). Sybase, SQL Server and CloudWatch were removed from the main branch and live on separate branches.

**Do I need a container desktop or a separate local Kubernetes tool?** No. The customer installation uses K3s with containerd. Building the MySQL and MongoDB workload images needs Podman.

**Which computers can run it?** macOS (through a Lima Ubuntu VM), Linux (Ubuntu or Debian) and Windows 10 or 11 (WSL 2). The platform needs about 12 GB or more of memory; 8 GB or more is the checked recommendation for the host, and small hosts run one database and one tool at a time.

**How do I install it?** Read `PRE_REQUISITES.md`, then run `bash setup/setup.sh` and `bash scripts/install/linux_host.sh validate` (it must end with `RESULT: PASS`). See `docs/CLIENT_SETUP.md`.

**Will cloud scopes cost money?** Yes. Clusters and their resources bill until destroyed. Always finish with destroy and the verification gate. See `docs/deployment-guides/cloud-deployment.md`.

**Does RunShore write to my own databases?** Not in Customer Integration. It connects read-only, refuses write-capable accounts and never changes your data. Deploy, workload, failover and recovery tests run only on databases RunShore itself deployed.

**Where are my credentials stored?** In `shared/secrets/runtime/` on your machine with owner-only permissions, and in Kubernetes secrets. They are not sent to the browser and are not in releases.

**Can Ask AI change my systems?** No. Its tools are read-only.

**Why does Ask AI say it used keyword search?** The embedding service is off, or the index does not match the documents. Turn TEI on (`docs/ask-ai-search.md`).

**What is proven?** See `docs/progress-and-status.md`. Code being present is not proof that something works.

**Something failed. Where do I look?** `docs/troubleshooting/known-failures.md`, then the activity feed or live logs for the action that failed.

**How do I add a database or a monitoring tool?** `docs/extending/adding-a-database.md` and `docs/extending/adding-an-observability-tool.md`.
