#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

echo
echo "========================================"
echo " PostgreSQL Environment Preparation"
echo "========================================"

#
# Required tools
#
for tool in kubectl helm; do
    command -v "${tool}" >/dev/null || {
        echo "[ERROR] ${tool} is not installed."
        exit 1
    }
done

#
# Kubernetes connectivity
#
kubectl get --raw='/readyz' >/dev/null

#
# Runtime directories
#
mkdir -p "${RESOURCE_LOG_DIR}"
mkdir -p "${RESOURCE_TMP_DIR}"
mkdir -p "${RESOURCE_REPORT_DIR}"

#
# Required configuration
#
required=(
    POSTGRES_NAMESPACE
    POSTGRES_CLUSTER_NAME
)

for var in "${required[@]}"; do
    if [[ -z "${!var:-}" ]]; then
        echo "[ERROR] ${var} is not defined."
        exit 1
    fi
done

#
# Namespace
#
kubectl get namespace "${POSTGRES_NAMESPACE}" >/dev/null 2>&1 \
|| kubectl create namespace "${POSTGRES_NAMESPACE}"

#
# Summary
#
cat <<EOF

Environment Ready

Namespace : ${POSTGRES_NAMESPACE}
Cluster   : ${POSTGRES_CLUSTER_NAME}

Logs      : ${RESOURCE_LOG_DIR}
Reports   : ${RESOURCE_REPORT_DIR}
Temp      : ${RESOURCE_TMP_DIR}

EOF

echo "[PASS] PostgreSQL deployment environment prepared."
