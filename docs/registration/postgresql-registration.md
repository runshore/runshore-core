# PostgreSQL registration

Status: scripts exist; NOT RUN on the clean host. Applies to the CloudNativePG cluster `platform-postgres` in
namespace `postgres`.

Prerequisite: PostgreSQL deployed and healthy (`docs/deployment-guides/postgresql-deployment.md`) and the tool running.
The deploy creates the read-only role `monitor`.

## PMM

`observability/pmm/registration/kubernetes/postgres/register_cnpg_service.sh`, six steps: read the monitoring
credentials from the cluster secret, find the PMM pod, authenticate the PMM agent to the server, remove any old
registration, register the service, verify it appears in the inventory. `unregister.sh` removes it (find pod,
authenticate, remove). `validate.sh` asks whether the database is in PMM's inventory.

## New Relic

`observability/newrelic/registration/kubernetes/postgres/register.sh`, eight steps: check prerequisites, converge the
monitoring account (`db-platform/postgres/deploy/kubernetes/create_newrelic_monitoring_user.sh`), read its
credentials, test the connection, write the telemetry secret `newrelic-postgres-secret`, add the integration to the
ConfigMap `newrelic-bundle-nrk8s-integrations-cfg`, restart the New Relic agents, validate. `unregister.sh` removes the
integration config and the secret, restarts the agents and checks removal.

## Splunk

`observability/splunk/registration/kubernetes/postgres/register.sh`, nine steps: resolve the collector credential,
create a local secret in the database namespace, apply RBAC, apply the Fluent Bit configuration and DaemonSet, wait for
the rollout, check for pipeline errors, then prove delivery: it raises a real PostgreSQL warning and confirms the event
arrives in Splunk. The state marker is `runtime/state/splunk-registration/postgres-kubernetes.json`.
`unregister.sh` removes the DaemonSet, configuration, RBAC and secret.

## Customer PostgreSQL

`observability/<tool>/registration/remote/postgresql/customer_db.sh` (see `docs/registration/README.md`). TLS
required (`sslmode=require`), read-only account.
