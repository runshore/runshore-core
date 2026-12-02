#!/usr/bin/env bash
# inhouse/server/mongodb/server.sh   (runshore-inhouse-v3a): a customer's MongoDB server (Percona Server for MongoDB).
# Usage: server.sh create|stop|start|drop   (inputs and output: ../lib/srv.sh)
set -u
STAGE="${1:-}"
case "$STAGE" in create|stop|start|drop) ;; *) echo "usage: $0 create|stop|start|drop"; echo "RESULT=FAIL"; exit 2;; esac
R="${R:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
. "$R/inhouse/server/lib/srv.sh"
srv_inputs
srv_lifecycle
case "$SRV_VERSION" in 6.0|7.0|8.0) pass "Percona Server for MongoDB $SRV_VERSION";; *) fail "version $SRV_VERSION is not offered (6.0, 7.0, 8.0)"; finish;; esac
imp_cluster; imp_secret
imp_apply "$(imp_sts "percona/percona-server-mongodb:${SRV_VERSION}" 27017 /data/db "          args: [\"--wiredTigerCacheSizeGB\", \"0.25\"]
          env:
            - {name: MONGO_INITDB_ROOT_USERNAME, value: root}
            - {name: MONGO_INITDB_ROOT_PASSWORD, valueFrom: {secretKeyRef: {name: ${SEC}, key: ROOT_PASSWORD}}}
          readinessProbe: {tcpSocket: {port: 27017}, initialDelaySeconds: 10, periodSeconds: 10}")"
imp_exec 'command -v mongorestore >/dev/null' && pass "mongorestore available in the server" || fail "mongorestore is not in percona/percona-server-mongodb:${SRV_VERSION}"
srv_ready 27017
finish
