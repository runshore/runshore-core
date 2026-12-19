#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

echo
echo "=================================================="
echo " CONNECT POSTGRES"
echo "=================================================="

echo "[INFO] Repository Root : ${REPO_ROOT}"
echo "[INFO] Resource Root   : ${RESOURCE_ROOT}"

echo
echo "[INFO] PostgreSQL Pods"
echo

kubectl get pods -n postgres

echo
echo "[INFO] Use kubectl exec against the desired pod"
echo
