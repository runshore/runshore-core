#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AZURE_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
VALIDATE_AKS="${AZURE_ROOT}/aks/validation/validate_aks.sh"

[[ -x "${VALIDATE_AKS}" ]] || {
    echo "[ERROR] AKS validation script unavailable: ${VALIDATE_AKS}"
    exit 1
}

exec "${VALIDATE_AKS}" "$@"
