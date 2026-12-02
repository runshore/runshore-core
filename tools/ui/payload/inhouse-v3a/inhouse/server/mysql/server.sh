#!/usr/bin/env bash
# inhouse/server/mysql/server.sh   (runshore-inhouse-v3a): a customer's MySQL server (Percona Server).
# Usage: server.sh create|stop|start|drop   (inputs and output: ../lib/srv.sh)
set -u
STAGE="${1:-}"
case "$STAGE" in create|stop|start|drop) ;; *) echo "usage: $0 create|stop|start|drop"; echo "RESULT=FAIL"; exit 2;; esac
R="${R:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
. "$R/inhouse/server/lib/srv.sh"
srv_inputs
srv_lifecycle
case "$SRV_VERSION" in 5.7|8.0|8.4) pass "Percona Server $SRV_VERSION";; *) fail "version $SRV_VERSION is not offered (5.7, 8.0, 8.4)"; finish;; esac
imp_cluster; imp_secret
imp_apply "$(imp_sts "percona/percona-server:${SRV_VERSION}" 3306 /var/lib/mysql "          args: [\"--log-bin-trust-function-creators=1\"]
          env: [{name: MYSQL_ROOT_PASSWORD, valueFrom: {secretKeyRef: {name: ${SEC}, key: ROOT_PASSWORD}}}]
          readinessProbe: {exec: {command: [bash, -c, 'MYSQL_PWD=\"\$MYSQL_ROOT_PASSWORD\" mysql -h127.0.0.1 -uroot -e \"SELECT 1\" >/dev/null']}, initialDelaySeconds: 15, periodSeconds: 10}")"
srv_ready 3306
finish
