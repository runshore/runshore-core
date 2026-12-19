#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"

LOG_FILE="${LOG_ROOT}/validate_metrics_server.log"

mkdir -p "${LOG_ROOT}"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " VALIDATE METRICS SERVER"
echo "=================================================="

kubectl get deployment metrics-server \
-n kube-system

echo
echo "[STEP] Waiting for Metrics API"
echo

for i in {1..30}
do
    if kubectl top nodes >/dev/null 2>&1
    then
        break
    fi

    sleep 10
done

echo
echo "[STEP] Node Metrics"
echo

kubectl top nodes

echo
echo "[STEP] Pod Metrics"
echo

kubectl top pods -A | head -20

echo
echo "[OK] Metrics Server validated"
echo
