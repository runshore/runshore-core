#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

source "${ROOT_DIR}/shared/env/mysql.env"

echo "======================================"
echo " PXC DIAGNOSTICS"
echo "======================================"

echo
echo "[STEP 1] Cluster"

kubectl get pxc -n "${MYSQL_NAMESPACE}"

echo
echo "[STEP 2] Pods"

kubectl get pods -n "${MYSQL_NAMESPACE}" -o wide

echo
echo "[STEP 3] PVCs"

kubectl get pvc -n "${MYSQL_NAMESPACE}"

echo
echo "[STEP 4] Services"

kubectl get svc -n "${MYSQL_NAMESPACE}"

echo
echo "[STEP 5] StatefulSets"

kubectl get sts -n "${MYSQL_NAMESPACE}"

echo
echo "[STEP 6] Operator logs"

kubectl logs deployment/pxc-operator \
-n "${MYSQL_NAMESPACE}" \
--tail=50 || true

echo
echo "[STEP 7] Cluster describe"

kubectl describe pxc "${PXC_CLUSTER_NAME}" \
-n "${MYSQL_NAMESPACE}" || true

echo
echo "[OK] Diagnostics complete"
