# MongoDB deployment (Kubernetes, Percona Server for MongoDB)

Status: NOT RUN on the clean host. An earlier live deploy took about five minutes twenty seconds, which is why deploy
scripts run in the background and the UI polls their progress.

## What gets deployed

MongoDB runs under the Percona Server for MongoDB operator in the namespace `mongodb` as a replica set (Helm release
`mongodb`). Values are in `db-platform/mongodb/manifests/values.yaml`. Backups use Percona Backup for MongoDB (PBM).

## How it is started

The backend runs `db-platform/mongodb/deploy/kubernetes/deploy.sh` with `SCOPE` set. The script sources
`shared/env/resolve_scope.sh` and prints `SCOPE`, `PLATFORM_TYPE` and `KUBE_CONTEXT` first.

## The three steps in deploy.sh

1. Provision backup storage and credentials. AWS uses `platform/cloud/shared/setup_mongodb_backup_creds.sh`; other
   scopes are handled inside `deploy_cluster.sh` (MinIO for local, secrets for GCS and Azure).
2. Install the operator and its custom resource definitions (`deploy_operator.sh`; Helm releases `psmdb-operator-crds`
   and `psmdb-operator`, values in `db-platform/mongodb/manifests/operator/values.yaml`).
3. Install the cluster (`deploy_cluster.sh`). It refuses to run while the namespace is terminating.

## Validate

`validate.sh` has seven steps: tooling and API, operator, custom resource, ready members, nodes are distinct,
persistent storage, evidence. It waits up to 180 seconds (`MONGODB_STATE_TIMEOUT`) for readiness.

## Recovery assessment

`db-platform/mongodb/pitr/kubernetes/run_pitr_demo.sh` needs continuous oplog archiving enabled. It seeds data, takes a
backup, inserts marker order 9999, adds later orders, waits until PBM has archived past the target, then restores in
place by date and checks the data. It is destructive to the running cluster by design.

## Known gap

NEEDS VERIFICATION: `ui/backend/catalog/validation.go` lists `ValidDestroyActions` without `mongodb`. Check whether
destroy for MongoDB is handled elsewhere before relying on the UI destroy button.
