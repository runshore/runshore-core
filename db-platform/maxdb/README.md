# SAP MaxDB

SAP MaxDB as a RunShore database on local Kubernetes: one instance, for learning and as a migration source.
Not for production, and not available on AWS, Azure or GCP.

Status: partly proven. On 1 January 2027 SAP's installer and `image/entrypoint.sh` ran with real MaxDB 7.9.11.15 on Ubuntu
24.04. NOT RUN yet: the Rocky Linux image build and the deployment on K3s.

| File | What it does |
|---|---|
| `image/build.sh` | Builds the image from the SAP package you downloaded. RunShore supplies no SAP software |
| `image/entrypoint.sh` | Runs in the pod: creates the database on first start, brings it online after that, stops it cleanly |
| `deploy/kubernetes/deploy.sh` | Idempotent. Imports the image into K3s, creates the Secret once, deploys, checks SQL |
| `deploy/kubernetes/validate.sh` | Read-only checks |
| `deploy/kubernetes/destroy.sh` | Removes the namespace, Secret and all data. Safe when nothing is deployed |
| `common/maxdb_common.sh` | Names, and the rule that keeps every command on the local Kubernetes context |

How to use it: `docs/deployment-guides/maxdb-deployment.md`. Learning: `docs/reference/maxdb-dba-guide.md` and
LEARN > Databases > SAP MaxDB. Migration: `docs/reference/maxdb-to-postgresql-migration.md`.

`runtime/` and `software/` are git-ignored: logs, the SAP package and the finished image never go into git.
