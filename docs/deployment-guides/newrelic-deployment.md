# New Relic deployment (Kubernetes)

Status: NOT RUN on the clean host.

## What gets deployed

The New Relic Kubernetes bundle (Helm chart `newrelic/nri-bundle`, release `newrelic-bundle`) in namespace `newrelic`.
It needs a New Relic licence key. The key is resolved from the ADMIN screen first (environment variable name
`NRIA_LICENSE_KEY`), is stored in the Kubernetes secret `newrelic-license-key`, and is never printed or committed.
Settings: `shared/env/newrelic.env.example`.

## Scripts

The backend runs these with `SCOPE` set (see `ui/backend/routes/platform_kubernetes.go`):

| Action | Script |
|---|---|
| Deploy | `observability/newrelic/deploy/kubernetes/deploy.sh` |
| Validate | `observability/newrelic/deploy/kubernetes/validate.sh` |
| Destroy | `observability/newrelic/deploy/kubernetes/destroy.sh` |

`validate.sh` has eight steps: tooling and API, namespace, Helm release, licence secret, deployments, daemonsets, pod
readiness, and a check that New Relic accepts the licence key.

## Order of operations

Deploy the tool first, then register each database (`docs/registration/README.md`). Destroying the tool is refused
while any database is still registered with it (`ui/backend/routes/observability_destroy_guard.go`), so unregister first.
