#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AZURE_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DESTROY_AKS="${AZURE_ROOT}/aks/destroy/destroy_aks.sh"

[[ -x "${DESTROY_AKS}" ]] || {
    echo "[ERROR] AKS destroy script unavailable: ${DESTROY_AKS}"
    exit 1
}

exec "${DESTROY_AKS}" "$@"
