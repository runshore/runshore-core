#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GCP_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
VALIDATE_GKE="${GCP_ROOT}/gke/validation/validate_gke.sh"

[[ -x "${VALIDATE_GKE}" ]] || {
    echo "[ERROR] GKE validation script unavailable: ${VALIDATE_GKE}"
    exit 1
}

exec "${VALIDATE_GKE}" "$@"
