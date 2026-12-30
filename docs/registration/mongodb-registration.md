# MongoDB registration

Status: scripts exist; NOT RUN on the clean host. Applies to the Percona Server for MongoDB replica set in namespace
`mongodb`.

Prerequisite: MongoDB deployed (`docs/deployment-guides/mongodb-deployment.md`) and the tool running.

## PMM

`observability/pmm/registration/kubernetes/mongodb/register_mongodb_replicaset.sh`, fourteen steps. It expects exactly
one MongoDB cluster, finds the replica-set service and the PMM client, retrieves the cluster-monitor credentials,
stages a TLS client certificate for PMM, removes any old registration, registers, cleans up the staged certificate
material, then validates the inventory and the client.

## New Relic

`observability/newrelic/registration/kubernetes/mongodb/register.sh`, eleven steps. New Relic reads MongoDB through a
metrics exporter: the script converges the exporter, waits for it, checks its metrics, adds the target to the
Prometheus integration, validates, and checks New Relic can scrape it.

## Splunk

`observability/splunk/registration/kubernetes/mongodb/register.sh` runs
`observability/splunk/mongodb-splunk-integration/deploy/configure.sh all` and writes the state marker
`runtime/state/splunk-registration/mongodb-kubernetes.json` after success.

## Customer MongoDB

`observability/<tool>/registration/remote/mongodb/customer_db.sh` (see `docs/registration/README.md`).
