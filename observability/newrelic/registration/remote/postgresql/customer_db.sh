#!/usr/bin/env bash
# observability/newrelic/registration/remote/postgresql/customer_db.sh   (runshore-cdb-tools)
# Registers a CUSTOMER PostgreSQL database with New Relic, as DEMO does (kubernetes/postgres/register.sh):
# an nri-postgresql entry in New Relic's integrations ConfigMap, pointed at the customer's host. Its own
# entry (<owner>-<name>-config.yml), so DEMO's postgres-config.yml is untouched.
# Usage: customer_db.sh test|register|unregister|monitor   (inputs and output: lib/nr_customer.sh)
set -u
ACTION="${1:-}"
case "$ACTION" in test|register|unregister|monitor) ;; *) echo "usage: $0 test|register|unregister|monitor"; echo "RESULT=FAIL"; exit 2;; esac
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
. "$R/observability/newrelic/registration/remote/lib/nr_customer.sh"
nr_inputs
DB="${CDB_DATABASE:-postgres}"
[[ "$DB" =~ ^[A-Za-z0-9_-]{1,63}$ ]] || { fail "invalid database name"; finish; }

if [ "$ACTION" = monitor ]; then
  if nr_has_integration; then pass "$CDB_NAME has its nri-postgresql entry in New Relic ($KEY)"; nr_monitor_json true "nri-postgresql"
  else fail "$CDB_NAME is not registered with New Relic"; nr_monitor_json false "nri-postgresql"; fi
  finish
fi
nr_check_newrelic
if [ "$ACTION" = unregister ]; then
  nr_remove_integration; nr_restart_agents; nr_state_remove; finish
fi
nr_net_check
[ "$ACTION" = test ] && finish
[ "$FAILS" -eq 0 ] || finish

# register -- DEMO's settings, TLS on (certificate not verified yet, as with PMM), every database listed.
nr_set_integration "integrations:
  - name: nri-postgresql
    env:
      HOSTNAME: ${HOST}
      PORT: ${CDB_PORT}
      USERNAME: ${CDB_USER}
      PASSWORD: @@PASSWORD@@
      DATABASE: ${DB}
      ENABLE_SSL: true
      TRUST_SERVER_CERTIFICATE: true
      COLLECTION_LIST: 'ALL'
    labels:
      environment: ${OWNER_TAG}
      runshore_customer: ${LABEL_CUSTOMER}
      runshore_database: ${CDB_NAME}
    interval: 15s
"
[ "$FAILS" -eq 0 ] || finish
nr_restart_agents
[ "$FAILS" -eq 0 ] || finish
nr_agent_log_check nri-postgresql
nr_state_write postgresql
finish
