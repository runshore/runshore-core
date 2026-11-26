#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

RUNTIME_ENV="${SCRIPT_DIR}/runtime.env"
PLATFORM_ENV="${ROOT_DIR}/platform/config/platform.env"
LOCAL_ENV="${ROOT_DIR}/platform/config/local.env"
DOCKER_NETWORK_LIB="${ROOT_DIR}/shared/lib/docker_network.sh"

STATE_DIR="${ROOT_DIR}/shared/state/splunk"
HEC_TOKEN_FILE="${STATE_DIR}/hec-token"

SPLUNK_READINESS_TIMEOUT="${SPLUNK_READINESS_TIMEOUT:-300}"
SPLUNK_READINESS_INTERVAL="${SPLUNK_READINESS_INTERVAL:-5}"

[[ -f "${PLATFORM_ENV}" ]] || {
    echo "[FAIL] Missing platform configuration:"
    echo "       ${PLATFORM_ENV}"
    exit 1
}

[[ -f "${RUNTIME_ENV}" ]] || {
    echo "[FAIL] Missing Splunk runtime configuration:"
    echo "       ${RUNTIME_ENV}"
    exit 1
}

source "${PLATFORM_ENV}"

if [[ -f "${LOCAL_ENV}" ]]; then
    if [ -f "${LOCAL_ENV}" ]; then source "${LOCAL_ENV}"; fi   # dbplat-optional-local-env
fi

source "${RUNTIME_ENV}"

# dbplat-splunk-terms: never accept Splunk's terms on the user's behalf.
# shellcheck disable=SC1091
source "${ROOT_DIR}/platform/lib/splunk_terms.sh"
splunk_terms_require "${ROOT_DIR}" || exit 1

: "${SPLUNK_CONTAINER:?SPLUNK_CONTAINER is not defined}"
: "${SPLUNK_IMAGE:?SPLUNK_IMAGE is not defined}"
: "${SPLUNK_WEB_PORT:?SPLUNK_WEB_PORT is not defined}"
: "${SPLUNK_HEC_PORT:?SPLUNK_HEC_PORT is not defined}"
: "${SPLUNK_ADMIN_PASSWORD:?SPLUNK_ADMIN_PASSWORD is not defined}"

SPLUNK_ETC_VOLUME="${SPLUNK_ETC_VOLUME:-${SPLUNK_CONTAINER}-etc}"
SPLUNK_VAR_VOLUME="${SPLUNK_VAR_VOLUME:-${SPLUNK_CONTAINER}-var}"

command -v docker >/dev/null 2>&1 || {
    echo "[FAIL] docker is unavailable."
    exit 1
}

command -v openssl >/dev/null 2>&1 || {
    echo "[FAIL] openssl is unavailable."
    exit 1
}

docker info >/dev/null 2>&1 || {
    echo "[FAIL] Docker daemon is unavailable."
    exit 1
}

mkdir -p "${STATE_DIR}"
chmod 700 "${STATE_DIR}"

resolve_hec_token() {
    local token

    if [[ -f "${HEC_TOKEN_FILE}" ]]; then
        token="$(cat "${HEC_TOKEN_FILE}")"

        if [[ ! "${token}" =~ ^[0-9a-fA-F]{36}$ ]]; then
            echo "[FAIL] Persisted Splunk HEC token is malformed."
            echo "       ${HEC_TOKEN_FILE}"
            exit 1
        fi

        echo "[INFO] Reusing persisted Splunk HEC token."
    else
        token="$(openssl rand -hex 18)"

        if [[ ! "${token}" =~ ^[0-9a-fA-F]{36}$ ]]; then
            echo "[FAIL] Generated Splunk HEC token is malformed."
            exit 1
        fi

        printf '%s\n' "${token}" > "${HEC_TOKEN_FILE}"
        chmod 600 "${HEC_TOKEN_FILE}"

        echo "[INFO] Generated new Splunk HEC token."
    fi

    SPLUNK_HEC_TOKEN="${token}"
    export SPLUNK_HEC_TOKEN
}

ensure_volume() {
    local volume_name="$1"

    if docker volume inspect "${volume_name}" >/dev/null 2>&1; then
        echo "[PASS] Docker volume exists: ${volume_name}"
    else
        echo "[INFO] Creating Docker volume: ${volume_name}"
        docker volume create "${volume_name}" >/dev/null
        echo "[PASS] Docker volume created: ${volume_name}"
    fi
}

get_container_mount_volume() {
    local container="$1"
    local destination="$2"

    docker inspect \
        --format "{{range .Mounts}}{{if eq .Destination \"${destination}\"}}{{.Name}}{{end}}{{end}}" \
        "${container}"
}

migrate_volume() {
    local source_volume="$1"
    local target_volume="$2"
    local description="$3"

    if [[ -z "${source_volume}" ]]; then
        echo "[INFO] No existing ${description} volume detected."
        return 0
    fi

    if [[ "${source_volume}" == "${target_volume}" ]]; then
        echo "[PASS] ${description} already uses persistent volume:"
        echo "       ${target_volume}"
        return 0
    fi

    echo
    echo "[INFO] Migrating Splunk ${description} data."
    echo "       Source: ${source_volume}"
    echo "       Target: ${target_volume}"

    docker run --rm \
        -v "${source_volume}:/source:ro" \
        -v "${target_volume}:/target" \
        alpine:3.20 \
        sh -c 'set -eu; cp -a /source/. /target/'

    echo "[PASS] Splunk ${description} data migrated."
}

wait_until_healthy() {
    local elapsed=0
    local status=""
    local health=""

    echo
    echo "[INFO] Waiting until Splunk is healthy..."
    echo "       Timeout : ${SPLUNK_READINESS_TIMEOUT}s"
    echo "       Polling : ${SPLUNK_READINESS_INTERVAL}s"

    while (( elapsed <= SPLUNK_READINESS_TIMEOUT )); do

        if ! docker inspect "${SPLUNK_CONTAINER}" >/dev/null 2>&1; then
            echo "[FAIL] Splunk container does not exist."
            exit 1
        fi

        status="$(
            docker inspect \
                --format '{{.State.Status}}' \
                "${SPLUNK_CONTAINER}"
        )"

        health="$(
            docker inspect \
                --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' \
                "${SPLUNK_CONTAINER}"
        )"

        case "${health}" in
            healthy)
                echo "[PASS] Splunk is healthy after ${elapsed}s."
                return 0
                ;;

            unhealthy)
                echo "[FAIL] Splunk became unhealthy."
                echo "       State : ${status}"
                echo "       Health: ${health}"
                echo
                echo "[INFO] Recent healthcheck output:"
                docker inspect \
                    --format '{{range .State.Health.Log}}{{.End}} exit={{.ExitCode}} {{printf "%s" .Output}}{{"\n"}}{{end}}' \
                    "${SPLUNK_CONTAINER}" | tail -10
                echo
                echo "[INFO] Splunk log tail:"
                docker logs --tail 80 "${SPLUNK_CONTAINER}" 2>&1 || true
                exit 1
                ;;

            starting)
                printf '[INFO] Splunk starting... elapsed=%ss\n' "${elapsed}"
                ;;

            none)
                echo "[FAIL] Splunk container has no Docker healthcheck."
                exit 1
                ;;

            *)
                printf '[INFO] Splunk state=%s health=%s elapsed=%ss\n' \
                    "${status}" \
                    "${health}" \
                    "${elapsed}"
                ;;
        esac

        if [[ "${status}" == "exited" || "${status}" == "dead" ]]; then
            echo "[FAIL] Splunk container stopped during startup."
            echo "       State : ${status}"
            echo "       Health: ${health}"
            echo
            echo "[INFO] Splunk log tail:"
            docker logs --tail 80 "${SPLUNK_CONTAINER}" 2>&1 || true
            exit 1
        fi

        sleep "${SPLUNK_READINESS_INTERVAL}"
        elapsed=$((elapsed + SPLUNK_READINESS_INTERVAL))
    done

    echo "[FAIL] Timed out waiting for Splunk to become healthy."
    echo "       Timeout : ${SPLUNK_READINESS_TIMEOUT}s"
    echo "       State   : ${status}"
    echo "       Health  : ${health}"
    echo
    echo "[INFO] Recent healthcheck output:"
    docker inspect \
        --format '{{range .State.Health.Log}}{{.End}} exit={{.ExitCode}} {{printf "%s" .Output}}{{"\n"}}{{end}}' \
        "${SPLUNK_CONTAINER}" | tail -10
    echo
    echo "[INFO] Splunk log tail:"
    docker logs --tail 80 "${SPLUNK_CONTAINER}" 2>&1 || true

    exit 1
}

resolve_hec_token

echo
echo "=================================================="
echo " SPLUNK PLATFORM DEPLOYMENT"
echo "=================================================="
echo
echo "Container : ${SPLUNK_CONTAINER}"
echo "Image     : ${SPLUNK_IMAGE}"
echo "Web       : http://localhost:${SPLUNK_WEB_PORT}"
echo "HEC       : https://localhost:${SPLUNK_HEC_PORT}"
echo "ETC       : ${SPLUNK_ETC_VOLUME}"
echo "VAR       : ${SPLUNK_VAR_VOLUME}"
echo

echo "[INFO] Ensuring assessment network..."

if [[ -f "${DOCKER_NETWORK_LIB}" ]]; then
    source "${DOCKER_NETWORK_LIB}"
    ensure_assessment_network
else
    if ! docker network inspect assessment-net >/dev/null 2>&1; then
        docker network create assessment-net >/dev/null
    fi
fi

echo
echo "[INFO] Preparing persistent Splunk volumes..."

ensure_volume "${SPLUNK_ETC_VOLUME}"
ensure_volume "${SPLUNK_VAR_VOLUME}"

EXISTING_ETC_VOLUME=""
EXISTING_VAR_VOLUME=""

if docker inspect "${SPLUNK_CONTAINER}" >/dev/null 2>&1; then
    EXISTING_ETC_VOLUME="$(
        get_container_mount_volume \
            "${SPLUNK_CONTAINER}" \
            "/opt/splunk/etc"
    )"

    EXISTING_VAR_VOLUME="$(
        get_container_mount_volume \
            "${SPLUNK_CONTAINER}" \
            "/opt/splunk/var"
    )"

    migrate_volume \
        "${EXISTING_ETC_VOLUME}" \
        "${SPLUNK_ETC_VOLUME}" \
        "configuration"

    migrate_volume \
        "${EXISTING_VAR_VOLUME}" \
        "${SPLUNK_VAR_VOLUME}" \
        "runtime"
else
    echo "[INFO] No existing Splunk container found."
    echo "[INFO] Named volumes will be used for initialisation."
fi

echo
echo "[INFO] Removing existing Splunk container..."

docker rm -f -v "${SPLUNK_CONTAINER}" >/dev/null 2>&1 || true

echo
echo "[INFO] Starting Splunk with persistent volumes..."

docker run -d \
    --network assessment-net \
    --name "${SPLUNK_CONTAINER}" \
    --hostname "${SPLUNK_CONTAINER}" \
    -e SPLUNK_GENERAL_TERMS="--accept-sgt-current-at-splunk-com" \
    -e SPLUNK_START_ARGS="--accept-license" \
    -e SPLUNK_PASSWORD="${SPLUNK_ADMIN_PASSWORD}" \
    -p "${SPLUNK_WEB_PORT}:8000" \
    -p "${SPLUNK_HEC_PORT}:8088" \
    -v "${SPLUNK_ETC_VOLUME}:/opt/splunk/etc" \
    -v "${SPLUNK_VAR_VOLUME}:/opt/splunk/var" \
    "${SPLUNK_IMAGE}"

wait_until_healthy

echo
echo "[INFO] Configuring HTTP Event Collector..."

docker exec \
    --user 0 \
    -e PLATFORM_HEC_TOKEN="${SPLUNK_HEC_TOKEN}" \
    "${SPLUNK_CONTAINER}" \
    /bin/bash -c '
set -Eeuo pipefail

CONF_DIR="/opt/splunk/etc/apps/splunk_httpinput/local"
CONF_FILE="${CONF_DIR}/inputs.conf"

mkdir -p "${CONF_DIR}"

cat > "${CONF_FILE}" <<INNER_EOF
[http]
disabled = 0
port = 8088

[http://platform-assessment]
disabled = 0
token = ${PLATFORM_HEC_TOKEN}
index = main
indexes = main
INNER_EOF

chown splunk:splunk "${CONF_DIR}"
chown splunk:splunk "${CONF_FILE}"

chmod 700 "${CONF_DIR}"
chmod 600 "${CONF_FILE}"
'

echo "[PASS] HEC configuration written."

echo
echo "[INFO] Restarting Splunk to load HEC configuration..."

docker restart "${SPLUNK_CONTAINER}" >/dev/null

wait_until_healthy

# dbplat-splunk-docker: workload + database stats feed and dashboards, like Kubernetes
SCOPE=docker bash "${ROOT_DIR}/observability/splunk/lib/workload_feed.sh" ensure || echo "[WARN] workload feed to Splunk not started"
SCOPE=docker bash "${ROOT_DIR}/observability/splunk/lib/install_dashboards.sh" || echo "[WARN] Splunk dashboards not installed"
bash "${ROOT_DIR}/platform/lib/ship_results.sh" || echo "[WARN] test results not sent"   # dbplat-results-ship

echo
echo "=================================================="
echo " SPLUNK DEPLOYED"
echo "=================================================="
echo
echo "Persistent volumes:"
echo "  ${SPLUNK_ETC_VOLUME}"
echo "  ${SPLUNK_VAR_VOLUME}"
echo
echo "HEC token state: ${HEC_TOKEN_FILE}"
echo
