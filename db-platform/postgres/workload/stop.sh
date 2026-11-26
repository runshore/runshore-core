#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

STATE_FILE="${SCRIPT_DIR}/../runtime/state.env"
DEPLOYMENT_TARGET="docker"

if [[ -f "${STATE_FILE}" ]]; then
    # shellcheck disable=SC1090
    source "${STATE_FILE}"
fi

# dbplat-scope-routing: the current scope wins over the saved state file.
# docker -> Docker stop; kubernetes and clouds -> Kubernetes stop (same as MySQL).
if [[ -n "${SCOPE:-}" ]]; then
    if [[ "${SCOPE}" == "docker" ]]; then DEPLOYMENT_TARGET="docker"; else DEPLOYMENT_TARGET="kubernetes"; fi
fi

case "${DEPLOYMENT_TARGET}" in
    docker)
        exec "${SCRIPT_DIR}/docker/stop.sh"
        ;;
    kubernetes)
        exec "${SCRIPT_DIR}/kubernetes/stop.sh"
        ;;
    *)
        echo "STATUS: ERROR"
        echo "[ERROR] Unsupported PostgreSQL workload scope: ${DEPLOYMENT_TARGET}"
        exit 1
        ;;
esac
