#!/usr/bin/env bash

set -Eeuo pipefail

echo "=================================================="
echo " STOP PGBENCH STRESS TEST"
echo "=================================================="

NAMESPACE="postgres"

POD_NAME=$(
kubectl get pods \
-n "${NAMESPACE}" \
-l cnpg.io/cluster=platform-postgres \
-o jsonpath='{.items[0].metadata.name}'
)

echo
echo "[INFO] Stopping pgbench..."
echo

kubectl exec \
-n "${NAMESPACE}" \
"${POD_NAME}" \
-- pkill -f pgbench || true

echo
echo "[OK] pgbench stopped"

