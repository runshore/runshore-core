#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

STATE_FILE="${SCRIPT_DIR}/../runtime/state.env"
DEPLOYMENT_TARGET=""   # runshore-containerd-no-docker: no silent default

if [[ -f "${STATE_FILE}" ]]; then
    # shellcheck disable=SC1090
    source "${STATE_FILE}"
fi

# dbplat-scope-routing: the current scope wins over the saved state file.
# kubernetes and clouds -> Kubernetes stop (same as MySQL); docker is rejected below.
if [[ -n "${SCOPE:-}" ]]; then
    if [[ "${SCOPE}" == "docker" ]]; then DEPLOYMENT_TARGET="docker"; else DEPLOYMENT_TARGET="kubernetes"; fi
fi

# Not deployed yet and no scope given: nothing can be running.
if [[ -z "${DEPLOYMENT_TARGET}" ]]; then
    echo "STATUS: IDLE"
    exit 0
fi

case "${DEPLOYMENT_TARGET}" in
    docker)
        echo "STATUS: ERROR"
        echo "[ERROR] PostgreSQL workload target 'docker' is not supported in the RunShore containerd edition (supported: kubernetes, aws, azure, gcp; Docker lives in runshore-v2)."
        exit 1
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
