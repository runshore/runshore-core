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

LOG_FILE="${LOG_ROOT}/destroy_metrics_server.log"

mkdir -p "${LOG_ROOT}"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " DESTROY METRICS SERVER"
echo "=================================================="

if kubectl get deployment metrics-server \
-n kube-system >/dev/null 2>&1
then

    echo
    echo "[STEP 1] Remove Metrics Server"

    kubectl delete -f \
https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml \
    --ignore-not-found=true

    echo
    echo "[STEP 2] Wait For Removal"

    for attempt in {1..30}
    do

        if ! kubectl get deployment metrics-server \
            -n kube-system >/dev/null 2>&1
        then
            echo "[OK] Metrics Server removed"
            break
        fi

        sleep 10

    done

else

    echo
    echo "[OK] Metrics Server already absent"

fi

echo
echo "[STEP 3] Validate"

if kubectl get deployment metrics-server \
-n kube-system >/dev/null 2>&1
then
    echo "[ERROR] Metrics Server still present"
    exit 1
fi

echo "[OK] Metrics Seecho "[OK] Metrics Seecho "[OK] Me========================================="
echo " METRICS SERVER DESTROY COMPLETE"
echo "=================================================="
