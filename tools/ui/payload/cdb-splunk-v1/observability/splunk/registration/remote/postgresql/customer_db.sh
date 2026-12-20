#!/usr/bin/env bash
# observability/splunk/registration/remote/postgresql/customer_db.sh   (runshore-cdb-splunk)
# Registers a CUSTOMER PostgreSQL database with Splunk: the OpenTelemetry postgresql receiver (TLS); metrics to Splunk.
# Usage: customer_db.sh test|register|unregister|monitor   (inputs and output: lib/sp_customer.sh)
set -u
ACTION="${1:-}"
case "$ACTION" in test|register|unregister|monitor) ;; *) echo "usage: $0 test|register|unregister|monitor"; echo "RESULT=FAIL"; exit 2;; esac
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
. "$R/observability/splunk/registration/remote/lib/sp_customer.sh"
sp_inputs
ENGINE=postgresql
DBS=""; [ -n "${CDB_DATABASE:-}" ] && DBS="
    databases: [\"${CDB_DATABASE}\"]"
sp_run_otel "OpenTelemetry postgresql receiver" postgresql "  postgresql:
    endpoint: \"${HOST}:${CDB_PORT}\"
    transport: tcp
    username: \"${CDB_USER}\"
    password: \${env:DB_PASSWORD}${DBS}
    collection_interval: 60s
    tls:
      insecure: false
      insecure_skip_verify: true"
