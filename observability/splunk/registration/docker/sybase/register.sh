#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# SYBASE -> SPLUNK DOCKER REGISTRATION
#
# Docker scope only.
#
# SAP ASE writes its log to an errorlog FILE inside the container
# (/opt/sap/ASE-*/install/<SERVER>.log), not to the container's output, so
# "docker logs" shows nothing. The collector follows that file through the
# Docker Engine API (docker exec ... tail -F) over the mounted Docker socket --
# no host bind mount needed (works on Docker Desktop/macOS and Linux).
# Registration is proven end to end: a marker line is followed from the
# errorlog into Splunk and found there by a Splunk search.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

RUNTIME_ENV="${ROOT_DIR}/observability/splunk/deploy/docker/runtime.env"

STATE_DIR="${ROOT_DIR}/shared/state/splunk"
HEC_TOKEN_FILE="${STATE_DIR}/hec-token"

SYBASE_CONTAINER="${SYBASE_CONTAINER:-sybase-assessment}"
SPLUNK_CONTAINER="${SPLUNK_CONTAINER:-splunk-assessment}"
COLLECTOR_CONTAINER="${COLLECTOR_CONTAINER:-sybase-splunk-collector}"
SPLUNK_INDEX="${SPLUNK_INDEX:-main}"
SPLUNK_SOURCETYPE="${SPLUNK_SOURCETYPE:-sybase:ase}"

###############################################################################
# Configuration
###############################################################################

[[ -f "${RUNTIME_ENV}" ]] || {
    echo "[ERROR] Missing Splunk runtime configuration:"
    echo "        ${RUNTIME_ENV}"
    exit 1
}

# shellcheck disable=SC1090
source "${RUNTIME_ENV}"

: "${SPLUNK_HEC_PORT:?SPLUNK_HEC_PORT is not defined}"

# shared end-to-end delivery check (same for every database)
# shellcheck disable=SC1090
source "${SCRIPT_DIR}/../lib/prove_delivery.sh"

###############################################################################
# Resolve authoritative Docker Splunk HEC token
###############################################################################

[[ -f "${HEC_TOKEN_FILE}" ]] || {
    echo "[ERROR] Splunk HEC token file does not exist:"
    echo "        ${HEC_TOKEN_FILE}"
    echo "[ERROR] Deploy Splunk first:"
    echo "        observability/splunk/deploy/docker/deploy.sh"
    exit 1
}

SPLUNK_HEC_TOKEN="$(tr -d '\r\n' < "${HEC_TOKEN_FILE}")"

# The token is whatever Splunk DEPLOY generated and Splunk accepts (deploy.sh makes
# 36 hex characters; standard Splunk tokens are 36 with dashes). Only reject
# what cannot be a token: empty, too short/long, spaces or odd characters.
if [[ ! "${SPLUNK_HEC_TOKEN}" =~ ^[0-9A-Za-z-]{32,64}$ ]]; then
    echo "[ERROR] Splunk HEC token is malformed (length ${#SPLUNK_HEC_TOKEN}; value not shown)."
    echo "[ERROR] Expected 32-64 letters, digits or dashes."
    echo "[ERROR] Re-run Splunk DEPLOY to recreate ${HEC_TOKEN_FILE}."
    exit 1
fi

export SPLUNK_HEC_TOKEN

###############################################################################
# Preconditions
###############################################################################

command -v docker >/dev/null 2>&1 || {
    echo "[ERROR] docker is unavailable."
    exit 1
}

docker info >/dev/null 2>&1 || {
    echo "[ERROR] Docker daemon is unavailable."
    exit 1
}

###############################################################################
# Header
###############################################################################

echo
echo "=================================================="
echo " REGISTER SYBASE LOGS INTO SPLUNK"
echo "=================================================="
echo

###############################################################################
# STEP 1
###############################################################################

echo "[STEP 1] Validate Sybase"

docker ps --format '{{.Names}}' | grep -qx "${SYBASE_CONTAINER}" || {
    echo "[ERROR] Sybase container is not running:"
    echo "        ${SYBASE_CONTAINER}"
    exit 1
}

echo "[PASS] Sybase container: ${SYBASE_CONTAINER}"

###############################################################################
# STEP 2
###############################################################################

echo
echo "[STEP 2] Validate Splunk"

docker ps --format '{{.Names}}' | grep -qx "${SPLUNK_CONTAINER}" || {
    echo "[ERROR] Splunk container is not running:"
    echo "        ${SPLUNK_CONTAINER}"
    exit 1
}

echo "[PASS] Splunk container: ${SPLUNK_CONTAINER}"

###############################################################################
# STEP 3
#
# Find the ASE errorlog (the data server's log, not the backup server's *_BS.log).
###############################################################################

echo
echo "[STEP 3] Find the ASE errorlog"

SYBASE_ERRORLOG="$(
    docker exec "${SYBASE_CONTAINER}" sh -c \
        'ls -1 /opt/sap/ASE-*/install/*.log 2>/dev/null | grep -v "_BS\.log$" | head -1' \
        2>/dev/null || true
)"

[[ -n "${SYBASE_ERRORLOG}" ]] || {
    echo "[ERROR] No ASE errorlog found in ${SYBASE_CONTAINER}"
    echo "        (expected /opt/sap/ASE-*/install/<SERVER>.log)"
    exit 1
}

docker exec "${SYBASE_CONTAINER}" test -r "${SYBASE_ERRORLOG}" || {
    echo "[ERROR] ASE errorlog is not readable: ${SYBASE_ERRORLOG}"
    exit 1
}

echo "[PASS] ASE errorlog: ${SYBASE_ERRORLOG}"

###############################################################################
# STEP 4
#
# Registration resource: sybase-splunk-collector
# Follows the errorlog (new lines only, so re-registering never duplicates)
# and sends each line to Splunk HEC. Re-follows if Sybase restarts.
###############################################################################

echo
echo "[STEP 4] Create Sybase Splunk collector"

docker rm -f -v "${COLLECTOR_CONTAINER}" >/dev/null 2>&1 || true

docker run -d \
    --name "${COLLECTOR_CONTAINER}" \
    --restart unless-stopped \
    --network assessment-net \
    -v /var/run/docker.sock:/var/run/docker.sock:ro \
    -e SYBASE_CONTAINER="${SYBASE_CONTAINER}" \
    -e SYBASE_ERRORLOG="${SYBASE_ERRORLOG}" \
    -e SPLUNK_HEC_TOKEN="${SPLUNK_HEC_TOKEN}" \
    -e SPLUNK_HEC_URL="https://${SPLUNK_CONTAINER}:8088/services/collector/event" \
    -e SPLUNK_INDEX="${SPLUNK_INDEX}" \
    -e SPLUNK_SOURCETYPE="${SPLUNK_SOURCETYPE}" \
    docker:cli \
    sh -c '
        set -u

        command -v docker >/dev/null 2>&1 || {
            echo "[ERROR] Docker CLI unavailable in collector."
            exit 1
        }

        apk add --no-cache curl jq >/dev/null || {
            echo "[ERROR] could not install curl/jq in collector."
            exit 1
        }

        echo "[INFO] Sybase -> Splunk collector starting."
        echo "[INFO] Following ${SYBASE_ERRORLOG} in ${SYBASE_CONTAINER}"

        while :; do
            docker exec "${SYBASE_CONTAINER}" tail -n 0 -F "${SYBASE_ERRORLOG}" 2>/dev/null |
            while IFS= read -r line; do
                [ -n "${line}" ] || continue

                payload="$(
                    printf "%s" "${line}" |
                    jq -Rs \
                        --arg st "${SPLUNK_SOURCETYPE}" \
                        --arg src "${SYBASE_ERRORLOG}" \
                        --arg h "${SYBASE_CONTAINER}" \
                        --arg i "${SPLUNK_INDEX}" \
                        "{event: ., sourcetype: \$st, source: \$src, host: \$h, index: \$i}"
                )"

                response="$(
                    curl -k -sS \
                        --connect-timeout 5 \
                        --max-time 15 \
                        -H "Authorization: Splunk ${SPLUNK_HEC_TOKEN}" \
                        -H "Content-Type: application/json" \
                        -d "${payload}" \
                        "${SPLUNK_HEC_URL}" 2>&1
                )"

                case "${response}" in
                    *"\"code\":0"*|*"\"code\": 0"*) ;;
                    *)
                        echo "[ERROR] Splunk HEC rejected Sybase log event:"
                        echo "${response}"
                        ;;
                esac
            done
            echo "[INFO] errorlog follow ended (Sybase restarted?) -- following again in 5s"
            sleep 5
        done
    ' >/dev/null

echo "[PASS] Sybase Splunk collector started."

###############################################################################
# STEP 5
###############################################################################

echo
echo "[STEP 5] Validate collector"

collector_status=""
for _ in $(seq 1 15); do
    collector_status="$(docker inspect --format '{{.State.Status}}' "${COLLECTOR_CONTAINER}" 2>/dev/null || true)"
    docker logs "${COLLECTOR_CONTAINER}" 2>&1 | grep -q "Following" && break
    sleep 2
done

if [[ "${collector_status}" != "running" ]] ||
   ! docker logs "${COLLECTOR_CONTAINER}" 2>&1 | grep -q "Following"; then
    echo "[ERROR] Sybase Splunk collector is not running."
    echo
    echo "===== COLLECTOR LOGS ====="
    docker logs "${COLLECTOR_CONTAINER}" 2>&1 || true
    exit 1
fi

echo "[PASS] Sybase Splunk collector running."

###############################################################################
# STEP 6
#
# End to end: add a marker line to the ASE errorlog, then find it in Splunk.
###############################################################################

echo
echo "[STEP 6] Prove Sybase logs reach Splunk"

dbplat_splunk_prove_delivery "${SYBASE_CONTAINER}" "${SPLUNK_SOURCETYPE}" "${SYBASE_ERRORLOG}" || {
    echo
    echo "===== COLLECTOR LOGS ====="
    docker logs --tail 20 "${COLLECTOR_CONTAINER}" 2>&1 || true
    exit 1
}

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " SYBASE -> SPLUNK REGISTRATION COMPLETE"
echo "=================================================="
echo "Splunk search: index=${SPLUNK_INDEX} sourcetype=\"${SPLUNK_SOURCETYPE}\""
echo
