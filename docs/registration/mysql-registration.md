# MySQL registration

Status: scripts exist; NOT RUN on the clean host. Applies to the Percona XtraDB Cluster `pxc-db` in namespace `mysql`.

Prerequisite: MySQL deployed (`docs/deployment-guides/mysql-deployment.md`) and the tool running.

## PMM

`observability/pmm/registration/kubernetes/mysql/register.sh` calls `register_pxc_service.sh`, seven steps: find the PMM
pod, authenticate the agent, retrieve the MySQL credentials, validate PMM, remove any old registration, register
MySQL, verify. The resource is discovered with the operator's cluster resource, so no name is hard-coded.

## New Relic

`observability/newrelic/registration/kubernetes/mysql/register.sh`, twelve steps: prerequisites, PXC health, find the
HAProxy endpoint, find the administrative credential, find a database pod, converge the New Relic monitoring
credential, converge the MySQL monitoring account, test it, write the telemetry secret, configure the integration,
restart the agents, validate.

## Splunk

`observability/splunk/registration/kubernetes/mysql/register.sh` runs
`observability/splunk/mysql-splunk-integration/deploy/configure.sh all` (prerequisites, discovery, collector secret,
the operator's log collector settings) and writes the state marker
`runtime/state/splunk-registration/mysql-kubernetes.json` only afterwards.

## Customer MySQL

`observability/<tool>/registration/remote/mysql/customer_db.sh` (see `docs/registration/README.md`). MySQL callers use
`--no-defaults` so a personal client file cannot override the supplied password.
