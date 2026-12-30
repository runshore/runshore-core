# Cloud deployment (AWS, Azure, GCP)

Status: the scripts exist for all three clouds and share one contract. Cloud deploy, destroy and the verification gate are NOT RUN in the clean-host evidence, because no cloud account was used. This guide describes the design from the code. Treat anything not marked as tested as unproven.

## One contract, three orchestrators

Each cloud has an orchestrator with three entry points: `platform/cloud/aws/orchestrator/`, `platform/cloud/azure/orchestrator/` and `platform/cloud/gcp/orchestrator/`, each holding `deploy.sh`, `validate.sh` and `destroy.sh`. The release quality gate checks that all three stay in step (cloud parity). A change to one cloud is applied to all, with exemptions written down.

| Cloud | Managed Kubernetes | Platform type | Default cluster name |
|---|---|---|---|
| AWS | EKS | `eks` | `database-assessment-platform-eks` |
| Azure | AKS | `aks` | `database-assessment-platform-aks` |
| GCP | GKE | `gke` | `database-assessment-platform-gke` |

Terraform creates and removes the cluster and its cloud resources. Everything above the cluster (storage, metrics, databases, monitoring tools) runs through `kubectl` and Helm with the same database and observability scripts used on the local scope. Those scripts receive the cloud through the `SCOPE` variable (`aws`, `azure` or `gcp`) and `shared/env/resolve_scope.sh`.

## Deploy actions

`deploy.sh` takes one action. The AWS orchestrator accepts: `infrastructure`, `kubernetes`, `storage`, `metrics`, `postgres`, `mysql`, `mongodb`, `pmm`, `newrelic`, `splunk` and `full`. Each action first makes sure what it depends on exists: asking for a database converges storage and Kubernetes first. Running an action twice is safe.

## Guards that run first

Every cloud orchestrator runs the same checks in this order before it changes anything:

1. Region check (`platform/lib/cloud_region.sh`): refuses a cluster deploy into a new region while the old cluster still exists.
2. Deploy identity check (`platform/lib/deploy_identity_guard.sh`): shows which account and project the deploy will use, and stops if it differs from what you entered under ADMIN, so resources never land in the wrong project.
3. Cloud login (`platform/lib/cloud_login.sh`): connects the cloud CLI using the credentials saved under ADMIN.
4. Platform access (`platform/lib/cloud_platform_access.sh`): the Terraform state store exists and `kubectl` is connected.
5. Ownership guard (`platform/lib/cloud_owner.sh`): one environment owns a shared cloud deployment at a time. See `docs/design-decisions/cloud-ownership-guard.md`.

## Destroy and the verification gate

Destroy follows the same sequence on all three clouds:

1. Remove databases and tools, and release Kubernetes-owned cloud resources such as load balancers and disks.
2. `terraform destroy`.
3. Sweep leftovers (the cloud-specific scripts under `platform/cloud/<cloud>/destroy/`).
4. Run a verification gate. The script fails if anything billable remains (for AWS: resources still tagged to the cluster, an EKS cluster, or the platform VPC).

"terraform destroy succeeded" is not proof of a clean account, because orphaned load balancers and disks keep billing. The Cloud Audit screen offers two read-only checks without deploying anything: Resource Inventory and Cleanup Validation. The same checks exist as scripts: `support/check_aws_clean.sh`, `support/check_azure_clean.sh`, `support/check_gcp_clean.sh`.

## Validate

`validate.sh` says "not deployed" and finishes successfully when no cluster exists. Otherwise it runs the real validation in `platform/lib/validate_platform.sh`.

## Backups per cloud

Databases back up to object storage that fits the cloud: S3 on AWS, Azure Blob Storage on Azure, Google Cloud Storage on GCP, and MinIO on the local scope. The scripts under `platform/cloud/shared/` create the backup credentials (for example `setup_postgres_backup_creds.sh`, `setup_mysql_backup_creds.sh`, `setup_mongodb_backup_creds.sh`).

## Before you deploy

- You need your own cloud account, a login method saved under ADMIN, and enough CPU quota. Cloud nodes used in testing were 4 vCPU and 16 GB; a deploy stops with a quota message if the account is too small. See `docs/CLIENT_SETUP.md` for accounts, quotas and costs.
- Cloud resources cost money until the destroy verification gate passes. Always finish with destroy and the gate.
- Changing the region of a cloud while a cluster exists is refused on purpose.

## Known gaps

- Cloud PostgreSQL recovery clones for AWS and Azure were recorded as not implemented in an older troubleshooting entry. Check `docs/progress-and-status.md` and the scripts under `db-platform/postgres/pitr/kubernetes/` for the current state.
- Per-cloud parity is checked by the quality gate; it is not proof that each cloud was exercised end to end.
