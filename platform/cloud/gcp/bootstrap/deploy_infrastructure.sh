#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GCP_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DEPLOY_GKE="${GCP_ROOT}/gke/bootstrap/deploy_gke.sh"

[[ -x "${DEPLOY_GKE}" ]] || {
    echo "[ERROR] GKE deployment script unavailable: ${DEPLOY_GKE}"
    exit 1
}

exec "${DEPLOY_GKE}" "$@"
