#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

STATE_FILE="${SCRIPT_DIR}/../runtime/state.env"
DEPLOYMENT_TARGET=""   # runshore-containerd-no-docker: no silent default

if [[ -f "${STATE_FILE}" ]]; then
    # shellcheck disable=SC1090
    source "${STATE_FILE}"
fi

case "${DEPLOYMENT_TARGET}" in
    docker)
        echo "STATUS: ERROR"
        echo "[ERROR] PostgreSQL workload target 'docker' is not supported in the RunShore containerd edition (supported: kubernetes, aws, azure, gcp; Docker lives in runshore-v2)."
        exit 1
        ;;
    kubernetes)
        exec "${SCRIPT_DIR}/kubernetes/start.sh"
        ;;
    *)
        echo "STATUS: ERROR"
        echo "[ERROR] Unsupported PostgreSQL workload scope: ${DEPLOYMENT_TARGET}"
        exit 1
        ;;
esac
