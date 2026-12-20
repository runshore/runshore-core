#!/usr/bin/env bash
# inhouse/server/postgresql/server.sh   (runshore-inhouse-v3a): a customer's PostgreSQL server.
# Usage: server.sh create|stop|start|drop   (inputs and output: ../lib/srv.sh)
set -u
STAGE="${1:-}"
case "$STAGE" in create|stop|start|drop) ;; *) echo "usage: $0 create|stop|start|drop"; echo "RESULT=FAIL"; exit 2;; esac
R="${R:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
. "$R/inhouse/server/lib/srv.sh"
srv_inputs
srv_lifecycle
case "$SRV_VERSION" in 13|14|15|16|17) pass "PostgreSQL $SRV_VERSION";; *) fail "version $SRV_VERSION is not offered (13-17)"; finish;; esac
imp_cluster; imp_secret
imp_apply "$(imp_sts "postgres:${SRV_VERSION}" 5432 /var/lib/postgresql/data "          env:
            - {name: POSTGRES_PASSWORD, valueFrom: {secretKeyRef: {name: ${SEC}, key: ROOT_PASSWORD}}}
            - {name: PGDATA, value: /var/lib/postgresql/data/pgdata}
          readinessProbe: {exec: {command: [pg_isready, -U, postgres]}, initialDelaySeconds: 10, periodSeconds: 10}")"
srv_ready 5432
finish
