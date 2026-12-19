#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AZURE_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DEPLOY_AKS="${AZURE_ROOT}/aks/bootstrap/deploy_aks.sh"

[[ -x "${DEPLOY_AKS}" ]] || {
    echo "[ERROR] AKS deployment script unavailable: ${DEPLOY_AKS}"
    exit 1
}

exec "${DEPLOY_AKS}" "$@"
