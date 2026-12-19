#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GCP_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DESTROY_GKE="${GCP_ROOT}/gke/destroy/destroy_gke.sh"

[[ -x "${DESTROY_GKE}" ]] || {
    echo "[ERROR] GKE destroy script unavailable: ${DESTROY_GKE}"
    exit 1
}

exec "${DESTROY_GKE}" "$@"
