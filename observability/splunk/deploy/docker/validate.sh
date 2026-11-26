#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

RUNTIME_ENV="${SCRIPT_DIR}/runtime.env"
STATE_DIR="${ROOT_DIR}/shared/state/splunk"
HEC_TOKEN_FILE="${STATE_DIR}/hec-token"

###############################################################################
# Runtime
###############################################################################

[[ -f "${RUNTIME_ENV}" ]] || {
    echo "[FAIL] Missing runtime configuration:"
    echo "       ${RUNTIME_ENV}"
    exit 1
}

# shellcheck disable=SC1090
source "${RUNTIME_ENV}"

: "${SPLUNK_CONTAINER:?SPLUNK_CONTAINER is not defined in runtime.env}"
: "${SPLUNK_HEC_PORT:?SPLUNK_HEC_PORT is not defined in runtime.env}"

###############################################################################
# Configuration
###############################################################################

TIMEOUT="${SPLUNK_VALIDATE_TIMEOUT:-180}"
INTERVAL="${SPLUNK_VALIDATE_INTERVAL:-5}"

HEC_URL="https://localhost:${SPLUNK_HEC_PORT}"
HEC_HEALTH_URL="${HEC_URL}/services/collector/health"
HEC_EVENT_URL="${HEC_URL}/services/collector/event"

###############################################################################
# Header
###############################################################################

echo
echo "=================================================="
echo " SPLUNK PLATFORM VALIDATION"
echo "=================================================="
echo

echo "Container : ${SPLUNK_CONTAINER}"
echo "HEC       : ${HEC_URL}"
echo "Timeout   : ${TIMEOUT}s"
echo

###############################################################################
# Docker preflight
###############################################################################

command -v docker >/dev/null 2>&1 || {
    echo "[FAIL] docker is not installed or unavailable in PATH."
    exit 1
}

command -v curl >/dev/null 2>&1 || {
    echo "[FAIL] curl is not installed or unavailable in PATH."
    exit 1
}

if ! docker info >/dev/null 2>&1; then
    echo "[FAIL] Docker daemon is not available."
    exit 1
fi

###############################################################################
# HEC token preflight
###############################################################################

if [[ ! -f "${HEC_TOKEN_FILE}" ]]; then
    echo "[FAIL] Splunk HEC token file does not exist:"
    echo "       ${HEC_TOKEN_FILE}"
    echo
    echo "Deploy Splunk before running validation."
    exit 1
fi

SPLUNK_HEC_TOKEN="$(cat "${HEC_TOKEN_FILE}")"

if [[ ! "${SPLUNK_HEC_TOKEN}" =~ ^[0-9a-fA-F]{36}$ ]]; then
    echo "[FAIL] Splunk HEC token is malformed."
    echo "       ${HEC_TOKEN_FILE}"
    exit 1
fi

###############################################################################
# Container existence
###############################################################################

if ! docker inspect "${SPLUNK_CONTAINER}" >/dev/null 2>&1; then
    echo "[FAIL] Splunk container does not exist: ${SPLUNK_CONTAINER}"
    echo
    echo "Deploy Splunk before running validation."
    exit 1
fi

###############################################################################
# Wait for readiness
###############################################################################

START="$(date +%s)"

while true
do
    NOW="$(date +%s)"
    ELAPSED=$((NOW - START))

    STATE="$(
        docker inspect \
            --format '{{.State.Status}}' \
            "${SPLUNK_CONTAINER}" 2>/dev/null || true
    )"

    HEALTH="$(
        docker inspect \
            --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' \
            "${SPLUNK_CONTAINER}" 2>/dev/null || true
    )"

    if [[ "${STATE}" == "running" && "${HEALTH}" == "healthy" ]]; then
        echo "[PASS] Splunk container is running and healthy."
        break
    fi

    case "${STATE}" in
        exited|dead|removing)
            echo "[FAIL] Splunk container entered terminal state: ${STATE}"
            echo
            echo "===== SPLUNK LOG TAIL ====="
            docker logs --tail 100 "${SPLUNK_CONTAINER}" 2>&1 || true
            exit 1
            ;;
        paused)
            echo "[FAIL] Splunk container is paused."
            exit 1
            ;;
    esac

    if (( ELAPSED >= TIMEOUT )); then
        echo "[FAIL] Timed out waiting for Splunk readiness."
        echo
        echo "State   : ${STATE:-unknown}"
        echo "Health  : ${HEALTH:-unknown}"
        echo "Elapsed : ${ELAPSED}s"
        echo
        echo "===== SPLUNK CONTAINER ====="
        docker ps -a \
            --filter "name=^/${SPLUNK_CONTAINER}$" \
            --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}' || true

        echo
        echo "===== SPLUNK LOG TAIL ====="
        docker logs --tail 100 "${SPLUNK_CONTAINER}" 2>&1 || true

        exit 1
    fi

    echo "[INFO] Splunk state=${STATE:-unknown} health=${HEALTH:-unknown} elapsed=${ELAPSED}s"

    sleep "${INTERVAL}"
done

###############################################################################
# Final running-state verification
###############################################################################

RUNNING="$(
    docker inspect \
        --format '{{.State.Running}}' \
        "${SPLUNK_CONTAINER}" 2>/dev/null || true
)"

if [[ "${RUNNING}" != "true" ]]; then
    echo "[FAIL] Splunk container is not running."
    exit 1
fi

echo
echo "=================================================="
echo " SPLUNK READY"
echo "=================================================="
echo

###############################################################################
# HEC health validation
###############################################################################

echo "[INFO] Validating Splunk HEC health endpoint..."

HEC_HEALTH_CODE="$(
    curl \
        -k \
        -sS \
        --connect-timeout 5 \
        --max-time 15 \
        -o /dev/null \
        -w '%{http_code}' \
        "${HEC_HEALTH_URL}"
)"

if [[ "${HEC_HEALTH_CODE}" != "200" ]]; then
    echo "[FAIL] Splunk HEC health endpoint returned HTTP ${HEC_HEALTH_CODE}."
    echo "       Endpoint: ${HEC_HEALTH_URL}"
    exit 1
fi

echo "[PASS] Splunk HEC health endpoint returned HTTP 200."

###############################################################################
# HEC ingestion validation
###############################################################################

echo
echo "[INFO] Validating Splunk HEC event ingestion..."

HEC_RESPONSE="$(
    curl \
        -k \
        -sS \
        --connect-timeout 5 \
        --max-time 15 \
        -H "Authorization: Splunk ${SPLUNK_HEC_TOKEN}" \
        -H "Content-Type: application/json" \
        -d '{
              "event": {
                "source": "platform-orchestration",
                "component": "splunk-docker-validation",
                "message": "HEC validation event"
              },
              "sourcetype": "_json",
              "index": "main"
            }' \
        "${HEC_EVENT_URL}"
)"

if [[ "${HEC_RESPONSE}" != *'"code":0'* &&
      "${HEC_RESPONSE}" != *'"code": 0'* ]]; then
    echo "[FAIL] Splunk rejected the HEC validation event."
    echo "${HEC_RESPONSE}"
    exit 1
fi

echo "[PASS] Splunk accepted HEC validation event."

###############################################################################
# Final result
###############################################################################

echo
echo "=================================================="
echo " SPLUNK VALIDATION PASSED"
echo "=================================================="
echo
