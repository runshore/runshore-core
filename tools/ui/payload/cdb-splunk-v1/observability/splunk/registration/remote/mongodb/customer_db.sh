#!/usr/bin/env bash
# observability/splunk/registration/remote/mongodb/customer_db.sh   (runshore-cdb-splunk)
# Registers a CUSTOMER MongoDB database with Splunk: the OpenTelemetry mongodb receiver (TLS, as the PMM and New Relic adapters); metrics to Splunk.
# Usage: customer_db.sh test|register|unregister|monitor   (inputs and output: lib/sp_customer.sh)
set -u
ACTION="${1:-}"
case "$ACTION" in test|register|unregister|monitor) ;; *) echo "usage: $0 test|register|unregister|monitor"; echo "RESULT=FAIL"; exit 2;; esac
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
. "$R/observability/splunk/registration/remote/lib/sp_customer.sh"
sp_inputs
ENGINE=mongodb
sp_run_otel "OpenTelemetry mongodb receiver" mongodb "  mongodb:
    hosts: [{endpoint: \"${HOST}:${CDB_PORT}\"}]
    username: \"${CDB_USER}\"
    password: \${env:DB_PASSWORD}
    collection_interval: 60s
    tls:
      insecure: false
      insecure_skip_verify: true"
