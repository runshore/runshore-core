#!/usr/bin/env bash
# observability/newrelic/registration/remote/mysql/customer_db.sh   (runshore-cdb-tools)
# Registers a CUSTOMER MySQL database with New Relic, as DEMO does (kubernetes/mysql/register.sh):
# an nri-mysql entry in New Relic's integrations ConfigMap with REMOTE_MONITORING and the extended
# InnoDB metrics, pointed at the customer's host. Its own entry (<owner>-<name>-config.yml), so DEMO's
# mysql-config.yml and every other customer database are untouched.
# Usage: customer_db.sh test|register|unregister|monitor   (inputs and output: lib/nr_customer.sh)
set -u
ACTION="${1:-}"
case "$ACTION" in test|register|unregister|monitor) ;; *) echo "usage: $0 test|register|unregister|monitor"; echo "RESULT=FAIL"; exit 2;; esac
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
. "$R/observability/newrelic/registration/remote/lib/nr_customer.sh"
nr_inputs

if [ "$ACTION" = monitor ]; then
  if nr_has_integration; then pass "$CDB_NAME has its nri-mysql entry in New Relic ($KEY)"; nr_monitor_json true "nri-mysql"
  else fail "$CDB_NAME is not registered with New Relic"; nr_monitor_json false "nri-mysql"; fi
  finish
fi
nr_check_newrelic
if [ "$ACTION" = unregister ]; then
  nr_remove_integration; nr_restart_agents; nr_state_remove; finish
fi
nr_net_check
[ "$ACTION" = test ] && finish
[ "$FAILS" -eq 0 ] || finish

# register -- the same settings as DEMO, plus TLS (the customer site requires encrypted connections;
# the server certificate is not verified yet, as with PMM).
nr_set_integration "integrations:
  - name: nri-mysql
    env:
      HOSTNAME: ${HOST}
      PORT: ${CDB_PORT}
      USERNAME: ${CDB_USER}
      PASSWORD: @@PASSWORD@@
      ENABLE_TLS: true
      INSECURE_SKIP_VERIFY: true
      REMOTE_MONITORING: true
      EXTENDED_METRICS: true
      EXTENDED_INNODB_METRICS: true
    labels:
      environment: ${OWNER_TAG}
      runshore_customer: ${LABEL_CUSTOMER}
      runshore_database: ${CDB_NAME}
    interval: 15s
"
[ "$FAILS" -eq 0 ] || finish
nr_restart_agents
[ "$FAILS" -eq 0 ] || finish
nr_agent_log_check nri-mysql
nr_state_write mysql
finish
