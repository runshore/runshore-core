#!/usr/bin/env bash

set -Eeuo pipefail

echo "=================================================="
echo " START PGBENCH STRESS TEST"
echo "=================================================="

NAMESPACE="postgres"

POD_NAME=$(
kubectl get pods \
-n "${NAMESPACE}" \
-l cnpg.io/cluster=platform-postgres \
-o jsonpath='{.items[0].metadata.name}'
)

PG_USER=$(
kubectl get secret platform-postgres-app \
-n "${NAMESPACE}" \
-o jsonpath='{.data.username}' \
| base64 -d
)

PG_PASSWORD=$(
kubectl get secret platform-postgres-app \
-n "${NAMESPACE}" \
-o jsonpath='{.data.password}' \
| base64 -d
)

PG_DATABASE=$(
kubectl get cluster \
platform-postgres \
-n "${NAMESPACE}" \
-o jsonpath='{.spec.bootstrap.initdb.database}' \
2>/dev/null || true
)

PG_DATABASE="${PG_DATABASE:-postgres}"

kubectl exec \
-n "${NAMESPACE}" \
"${POD_NAME}" \
-- bash -c "
export PGPASSWORD='${PG_PASSWORD}'

nohup pgbench \
-c 20 \
-j 4 \
-T 3600 \
-h 127.0.0.1 \
-U '${PG_USER}' \
'${PG_DATABASE}' \
> /tmp/pgbench.log 2>&1 &
"

echo
echo "[OK] pgbench started"

