#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
RUNTIME_ENV="${SCRIPT_DIR}/runtime.env"

###############################################################################
# Configuration
###############################################################################

[[ -f "${RUNTIME_ENV}" ]] || {
    echo "[FAIL] Missing PMM runtime configuration: ${RUNTIME_ENV}"
    exit 1
}

# shellcheck disable=SC1090
source "${RUNTIME_ENV}"

: "${PMM_CONTAINER:?PMM_CONTAINER is not defined in runtime.env}"

PMM_HEALTH_TIMEOUT="${PMM_HEALTH_TIMEOUT:-180}"
PMM_HEALTH_INTERVAL="${PMM_HEALTH_INTERVAL:-5}"

###############################################################################
# Header
###############################################################################

echo
echo "=================================================="
echo " PMM PLATFORM VALIDATION"
echo "=================================================="
echo
echo "Container : ${PMM_CONTAINER}"
echo "Timeout   : ${PMM_HEALTH_TIMEOUT}s"
echo

###############################################################################
# Docker availability
###############################################################################

if ! command -v docker >/dev/null 2>&1; then
    echo "[FAIL] Docker CLI is not available."
    exit 1
fi

if ! docker info >/dev/null 2>&1; then
    echo "[FAIL] Docker daemon is not available."
    exit 1
fi

###############################################################################
# Container existence
###############################################################################

if ! docker inspect "${PMM_CONTAINER}" >/dev/null 2>&1; then
    echo "[FAIL] PMM container does not exist: ${PMM_CONTAINER}"
    echo
    echo "Deploy PMM before running validation."
    exit 1
fi

###############################################################################
# Bounded health validation
###############################################################################

START_TIME="$(date +%s)"
LAST_HEALTH=""

while true
do
    NOW="$(date +%s)"
    ELAPSED=$((NOW - START_TIME))

    STATE="$(
        docker inspect \
            --format '{{.State.Status}}' \
            "${PMM_CONTAINER}" 2>/dev/null || true
    )"

    HEALTH="$(
        docker inspect \
            --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' \
            "${PMM_CONTAINER}" 2>/dev/null || true
    )"

    if [[ -z "${STATE}" ]]; then
        echo "[FAIL] Unable to inspect PMM container state."
        exit 1
    fi

    case "${STATE}" in
        exited|dead|removing)
            echo "[FAIL] PMM container entered terminal state: ${STATE}"
            echo
            echo "===== PMM LOG TAIL ====="
            docker logs --tail 100 "${PMM_CONTAINER}" 2>&1 || true
            exit 1
            ;;
        running|created|restarting|paused)
            ;;
        *)
            echo "[FAIL] Unexpected PMM container state: ${STATE}"
            echo
            echo "===== PMM LOG TAIL ====="
            docker logs --tail 100 "${PMM_CONTAINER}" 2>&1 || true
            exit 1
            ;;
    esac

    if [[ "${STATE}" == "running" && "${HEALTH}" == "healthy" ]]; then
        echo "[PASS] PMM container is running and healthy."
        # shellcheck disable=SC1091
        source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/credential_checks.sh"
        # dbplat-pmm-token: a new container never knows the old token -> make one
        SCOPE=docker PMM_CONTAINER="${PMM_CONTAINER}" \
            bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../lib/ensure_token.sh" || true
        # dbplat-pmm-token-fresh: a token just made is in ADMIN; the environment still holds the old copy
        unset PMM_SERVER_TOKEN
        check_pmm_token_docker "${PMM_CONTAINER}" || exit 1
        echo
        echo "=================================================="
        echo " PMM READY"
        echo "=================================================="
        echo
        exit 0
    fi

    # PMM can transiently report "unhealthy" while its internal services
    # initialise. Do not fail immediately. The bounded timeout below remains
    # the authoritative startup deadline.
    if [[ "${HEALTH}" != "${LAST_HEALTH}" ]]; then
        echo "[INFO] PMM state=${STATE} health=${HEALTH} elapsed=${ELAPSED}s"
        LAST_HEALTH="${HEALTH}"
    else
        echo "[INFO] PMM state=${STATE} health=${HEALTH} elapsed=${ELAPSED}s"
    fi

    if (( ELAPSED >= PMM_HEALTH_TIMEOUT )); then
        echo
        echo "[FAIL] PMM did not become healthy within ${PMM_HEALTH_TIMEOUT}s."
        echo "Final state  : ${STATE}"
        echo "Final health : ${HEALTH}"
        echo
        echo "===== PMM CONTAINER ====="
        docker ps -a \
            --filter "name=^/${PMM_CONTAINER}$" \
            --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}' || true

        echo
        docker logs --tail 100 "${PMM_CONTAINER}" 2>&1 || true

        exit 1
    fi

    sleep "${PMM_HEALTH_INTERVAL}"
done
