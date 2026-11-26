#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

STATE_FILE="${SCRIPT_DIR}/../runtime/state.env"
DEPLOYMENT_TARGET="docker"

if [[ -f "${STATE_FILE}" ]]; then
    # shellcheck disable=SC1090
    source "${STATE_FILE}"
fi

case "${DEPLOYMENT_TARGET}" in
    docker)
        exec "${SCRIPT_DIR}/docker/status.sh"
        ;;
    kubernetes)
        exec "${SCRIPT_DIR}/kubernetes/status.sh"
        ;;
    *)
        echo "STATUS: ERROR"
        echo "[ERROR] Unsupported PostgreSQL workload scope: ${DEPLOYMENT_TARGET}"
        exit 1
        ;;
esac
