# MySQL deployment (Kubernetes, Percona XtraDB Cluster)

Status: NOT RUN on the clean host. The scripts were used on earlier hosts; they have not been re-proven on the new
clean install (see `docs/progress-and-status.md`).

## What gets deployed

MySQL runs under the Percona XtraDB Cluster operator. Defaults in `shared/env/mysql.env.example`: namespace `mysql`,
cluster `pxc-db`, three database nodes (`PXC_SIZE`), two HAProxy pods (`HAPROXY_SIZE`), 20Gi storage per node
(`PXC_STORAGE`), and pinned images for the server, operator and PMM client.

## How it is started

The backend runs `db-platform/mysql/deploy/kubernetes/deploy.sh` with `SCOPE` set. Same script for all scopes.

## The four steps in deploy.sh

1. Create secrets (`create_secrets.sh`). Values are never printed.
2. Provision backup storage for the provider. AWS uses S3 through `platform/cloud/shared/setup_mysql_backup_creds.sh`;
   GCP and Azure use their own setup scripts; the local scope deploys MinIO with
   `db-platform/mysql/backup/minio/kubernetes/deploy_minio.sh`.
3. Install the operator (`deploy_operator.sh`; Helm release `pxc-operator`, values in
   `db-platform/mysql/manifests/operator/values.yaml`).
4. Render and apply the cluster (`deploy_cluster.sh`, template `db-platform/mysql/manifests/pxc-cluster.yaml.tpl`,
   output `runtime/rendered/mysql/pxc-cluster.yaml`).

## Validate

`validate.sh` has seven checks: prerequisites, operator, PXC resource, pods, services, storage, evidence. If the PXC
resource does not exist it skips with exit 0, because nothing is deployed. It waits up to 180 seconds
(`MYSQL_STATE_TIMEOUT`) while the cluster is still initialising.

## Destroy and recover

`destroy.sh` removes the cluster resources. `recover_cluster.sh` is the operator recovery path.
`diagnostics/diagnose_pxc_cluster.sh` gathers diagnostic output.

## Recovery assessment

`db-platform/mysql/pitr/kubernetes/run_pitr_demo.sh` uses the operator's restore resource. Unlike PostgreSQL it restores
in place into the cluster, so the operator may recreate HAProxy, PITR and database pods during the run.

## Workload

`db-platform/mysql/workload/` (top-level `start.sh`, `stop.sh`, `status.sh` for MySQL) runs the sysbench workload.
The workload image is built with Podman; Podman is not installed by default.
