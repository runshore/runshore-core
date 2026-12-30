# PostgreSQL deployment (Kubernetes)

Status: PostgreSQL is the one database whose full path is proven on a clean host (COMPLETE, see `docs/progress-and-status.md`).
All paths below are relative to the repository root.

## What gets deployed

PostgreSQL runs under the CloudNativePG operator. RunShore creates a three-instance cluster named `platform-postgres`
in the namespace `postgres`, with a database `appdb` owned by `appuser` and a read-only monitoring role `monitor`.
Names come from `shared/env/postgres.env` (copy of `shared/env/postgres.env.example`).

## How it is started

The UI calls the backend, which runs `db-platform/postgres/deploy/kubernetes/deploy.sh` with `SCOPE` set to
`kubernetes`, `aws`, `azure` or `gcp`. The script is the same for every scope. `SCOPE` is resolved by
`shared/env/resolve_scope.sh` from `shared/config/scopes.json`. A missing or unknown scope stops the script.

The backend finds `deploy.sh`, `validate.sh` and `destroy.sh` by folder convention
(`db-platform/<database>/deploy/kubernetes/`). See `docs/extending/adding-a-database.md`.

## The ten steps in deploy.sh

1. Check prerequisites (`kubectl`, `helm`).
2. Check the Kubernetes platform is reachable.
3. Resolve the cloud provider (from `CLOUD_PROVIDER`, else `runtime/state/scope.json`, default local).
4. Install the CloudNativePG operator (`deploy_cnpg_operator.sh`, namespace `cnpg-system`) and the Barman Cloud plugin
   (`deploy_barman_cloud_plugin.sh`) used for backups.
5. Create the application secret `platform-postgres-app` (`create_postgresql_secret.sh`). Secret values are never printed.
6. Provision backup storage for the provider: S3 on AWS, Azure Blob, Google Cloud Storage, or MinIO for the local scope
   (`create_s3_backup_secret.sh`, `create_azure_backup_secret.sh`, `create_gcp_backup_secret.sh`).
7. Render and apply the cluster manifest (`deploy_postgresql_platform.sh`). Templates live in
   `db-platform/postgres/manifests/cnpg/` (`cluster.yaml.tpl` for AWS and the default, plus `.azure.tpl`, `.gcp.tpl`,
   `.minio.tpl`). Rendered files go to `runtime/rendered/`. The script waits up to 900 seconds.
8. Create the monitoring user (`create_monitoring_user.sh`).
9. Validate (`validate.sh`).
10. Collect evidence (`publish_connection_info.sh`, `publish_runtime_state.sh`).

## Validate

`db-platform/postgres/deploy/kubernetes/validate.sh` is read-only and repeatable. It checks prerequisites, the operator,
the cluster, pods, services, storage, secrets, connectivity, the monitoring user and a final platform check.
It requires exactly one primary.

## Destroy

`db-platform/postgres/deploy/kubernetes/destroy.sh` deletes the clusters, waits for the pods to stop, then removes the
CloudNativePG Helm release and namespace. Destroy a database's observability registrations first
(see `docs/registration/README.md`).

## Recovery assessment (point in time)

`db-platform/postgres/pitr/kubernetes/run_pitr_demo.sh` seeds baseline orders 5001 to 5003, takes a real backup, inserts
a marker order 9999, records the commit time, inserts a later "failure" order 10000, clones the cluster to just after
9999, and checks the clone has 5001 to 5003 and 9999 but not 10000. It clones, so the live cluster is not restored over.

## Workload

`db-platform/postgres/workload/{start,stop,status}.sh` start, stop and report the load generator for this database.

## Known gaps

- NEEDS VERIFICATION: one deprecation warning mentioning `barmanObjectStore` was seen after the clean-host assessment.
  The manifests and `deploy_cnpg_operator.sh` still use that setting on purpose and pin the operator below the release
  that removes it. Which manifest raises the warning has not been confirmed.
- The files under `platform/capabilities/databases/` and `db-platform/postgres/metadata.yaml` still name old paths that
  no longer exist. They are not read by the deploy path. Treat the scripts above as the contract.
