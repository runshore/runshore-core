#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Paths
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

RUNTIME_ENV="${SCRIPT_DIR}/runtime.env"

###############################################################################
# Configuration
###############################################################################

[[ -f "${RUNTIME_ENV}" ]] || {
    echo "[FAIL] Missing New Relic Docker runtime configuration:"
    echo "       ${RUNTIME_ENV}"
    exit 1
}

# shellcheck disable=SC1090
source "${RUNTIME_ENV}"

: "${NEWRELIC_CONTAINER:?NEWRELIC_CONTAINER is not defined in runtime.env}"

NEWRELIC_STARTUP_TIMEOUT="${NEWRELIC_STARTUP_TIMEOUT:-60}"
NEWRELIC_STARTUP_INTERVAL="${NEWRELIC_STARTUP_INTERVAL:-2}"

###############################################################################
# Header
###############################################################################

echo
echo "=================================================="
echo " NEW RELIC PLATFORM VALIDATION"
echo "=================================================="
echo
echo "Container : ${NEWRELIC_CONTAINER}"
echo "Timeout   : ${NEWRELIC_STARTUP_TIMEOUT}s"
echo

###############################################################################
# Docker preflight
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

if ! docker inspect "${NEWRELIC_CONTAINER}" >/dev/null 2>&1; then
    echo "[FAIL] New Relic container does not exist: ${NEWRELIC_CONTAINER}"
    echo
    echo "Deploy New Relic before running validation."
    exit 1
fi

###############################################################################
# Bounded startup validation
###############################################################################

START_TIME="$(date +%s)"

while true
do
    NOW="$(date +%s)"
    ELAPSED=$((NOW - START_TIME))

    STATE="$(
        docker inspect \
            --format '{{.State.Status}}' \
            "${NEWRELIC_CONTAINER}" 2>/dev/null || true
    )"

    case "${STATE}" in
        running)
            ;;

        exited|dead|removing)
            echo "[FAIL] New Relic container entered terminal state: ${STATE}"
            echo
            echo "===== NEW RELIC LOG TAIL ====="
            docker logs --tail 100 "${NEWRELIC_CONTAINER}" 2>&1 || true
            exit 1
            ;;

        created|restarting|paused)
            echo "[INFO] New Relic state=${STATE} elapsed=${ELAPSED}s"
            ;;

        "")
            echo "[FAIL] Unable to inspect New Relic container state."
            exit 1
            ;;

        *)
            echo "[FAIL] Unexpected New Relic container state: ${STATE}"
            echo
            echo "===== NEW RELIC LOG TAIL ====="
            docker logs --tail 100 "${NEWRELIC_CONTAINER}" 2>&1 || true
            exit 1
            ;;
    esac

    if [[ "${STATE}" == "running" ]]; then
        if docker exec "${NEWRELIC_CONTAINER}" \
            sh -c '
                if command -v pgrep >/dev/null 2>&1; then
                    pgrep -f "[n]ewrelic-infra" >/dev/null
                else
                    ps 2>/dev/null | grep -q "[n]ewrelic-infra"
                fi
            ' >/dev/null 2>&1
        then
            echo "[PASS] New Relic container is running."
            echo "[PASS] New Relic Infrastructure agent process is running."
            # shellcheck disable=SC1091
            source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/credential_checks.sh"
            check_newrelic_license_docker "${NEWRELIC_CONTAINER}" || exit 1

            echo
            echo "=================================================="
            echo " NEW RELIC READY"
            echo "=================================================="
            echo

            exit 0
        fi

        echo "[INFO] Container running; waiting for New Relic Infrastructure agent..."
    fi

    if (( ELAPSED >= NEWRELIC_STARTUP_TIMEOUT )); then
        echo
        echo "[FAIL] New Relic did not become ready within ${NEWRELIC_STARTUP_TIMEOUT}s."
        echo "Final state : ${STATE}"

        echo
        echo "===== NEW RELIC CONTAINER ====="

        docker ps -a \
            --filter "name=^/${NEWRELIC_CONTAINER}$" \
            --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}' || true

        echo
        echo "===== NEW RELIC LOG TAIL ====="

        docker logs --tail 100 "${NEWRELIC_CONTAINER}" 2>&1 || true

        exit 1
    fi

    sleep "${NEWRELIC_STARTUP_INTERVAL}"
done
