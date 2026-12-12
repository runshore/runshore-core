#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Splunk Web access lifecycle helper
#
# Kubernetes:
#   localhost:${SPLUNK_WEB_LOCAL_PORT}
#       -> kubectl port-forward
#       -> ${SPLUNK_WEB_SERVICE}:${SPLUNK_WEB_SERVICE_PORT}
#
# Docker:
#   localhost:${SPLUNK_WEB_LOCAL_PORT}
#       -> Docker published port
#
# This helper manages only the Kubernetes port-forward process.
# Docker Web access is managed by the Docker container lifecycle.
###############################################################################

splunk_web_forward_init() {
    : "${ROOT_DIR:?ROOT_DIR must be set}"
    : "${SPLUNK_NAMESPACE:?SPLUNK_NAMESPACE must be set}"
    : "${SPLUNK_WEB_SERVICE:?SPLUNK_WEB_SERVICE must be set}"
    : "${SPLUNK_WEB_SERVICE_PORT:?SPLUNK_WEB_SERVICE_PORT must be set}"
    : "${SPLUNK_WEB_LOCAL_PORT:?SPLUNK_WEB_LOCAL_PORT must be set}"

    SPLUNK_STATE_DIR="${SPLUNK_STATE_DIR:-${ROOT_DIR}/shared/state/splunk}"
    SPLUNK_WEB_PID_FILE="${SPLUNK_WEB_PID_FILE:-${SPLUNK_STATE_DIR}/web-port-forward.pid}"
    SPLUNK_WEB_LOG_FILE="${SPLUNK_WEB_LOG_FILE:-${SPLUNK_STATE_DIR}/web-port-forward.log}"
    SPLUNK_WEB_PROTOCOL="${SPLUNK_WEB_PROTOCOL:-http}"
    SPLUNK_WEB_URL="${SPLUNK_WEB_URL:-${SPLUNK_WEB_PROTOCOL}://localhost:${SPLUNK_WEB_LOCAL_PORT}/}"
}

splunk_web_forward_pid() {
    local pid=""

    if [[ -f "${SPLUNK_WEB_PID_FILE}" ]]; then
        pid="$(cat "${SPLUNK_WEB_PID_FILE}" 2>/dev/null || true)"
    fi

    [[ "${pid}" =~ ^[0-9]+$ ]] || return 1
    printf '%s\n' "${pid}"
}

splunk_web_forward_process_alive() {
    local pid="${1:-}"

    [[ "${pid}" =~ ^[0-9]+$ ]] || return 1
    kill -0 "${pid}" 2>/dev/null
}

splunk_web_forward_matches() {
    local pid="${1:-}"
    local command_line=""

    [[ "${pid}" =~ ^[0-9]+$ ]] || return 1

    command_line="$(ps -p "${pid}" -o command= 2>/dev/null || true)"

    [[ "${command_line}" == *"kubectl"* ]] || return 1
    [[ "${command_line}" == *"port-forward"* ]] || return 1
    [[ "${command_line}" == *"${SPLUNK_WEB_SERVICE}"* ]] || return 1
    [[ "${command_line}" == *"${SPLUNK_WEB_LOCAL_PORT}:${SPLUNK_WEB_SERVICE_PORT}"* ]] || return 1
}

splunk_web_forward_listener_pids() {
    lsof -nP \
        -iTCP:"${SPLUNK_WEB_LOCAL_PORT}" \
        -sTCP:LISTEN \
        -t 2>/dev/null |
        sort -u || true
}

splunk_web_forward_health() {
    local status=""

    status="$(
        curl \
            --silent \
            --show-error \
            --output /dev/null \
            --write-out '%{http_code}' \
            --max-time 5 \
            "${SPLUNK_WEB_URL}" \
            2>/dev/null || true
    )"

    case "${status}" in
        2*|3*)
            printf '%s\n' "${status}"
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

splunk_web_forward_stop_pid() {
    local pid="${1:-}"

    [[ "${pid}" =~ ^[0-9]+$ ]] || return 0

    if ! kill -0 "${pid}" 2>/dev/null; then
        return 0
    fi

    echo "[INFO] Stopping Splunk Web port-forward PID ${pid}"
    kill "${pid}" 2>/dev/null || true

    for _ in {1..20}; do
        if ! kill -0 "${pid}" 2>/dev/null; then
            return 0
        fi
        sleep 0.25
    done

    echo "[WARN] Port-forward PID ${pid} did not stop gracefully; sending SIGKILL"
    kill -9 "${pid}" 2>/dev/null || true
}

splunk_web_forward_find_legacy_pids() {
    ps axww |
        awk \
            -v port="${SPLUNK_WEB_LOCAL_PORT}" \
            -v service="${SPLUNK_WEB_SERVICE}" \
            -v service_port="${SPLUNK_WEB_SERVICE_PORT}" '
            $0 ~ /kubectl[[:space:]]+port-forward/ &&
            $0 ~ service &&
            $0 ~ port ":" service_port {
                print $1
            }
        ' |
        sort -u || true
}

splunk_web_forward_stop() {
    splunk_web_forward_init

    local managed_pid=""
    local pid=""
    local stopped=0

    echo "[INFO] Checking Splunk Web forwarding process"

    managed_pid="$(splunk_web_forward_pid || true)"

    if [[ -n "${managed_pid}" ]]; then
        if splunk_web_forward_process_alive "${managed_pid}" &&
           splunk_web_forward_matches "${managed_pid}"
        then
            splunk_web_forward_stop_pid "${managed_pid}"
            stopped=1
        else
            echo "[INFO] Stored Splunk Web PID is stale or does not match"
        fi

        rm -f "${SPLUNK_WEB_PID_FILE}"
    fi

    while IFS= read -r pid; do
        [[ -n "${pid}" ]] || continue
        [[ "${pid}" == "$$" ]] && continue

        if [[ "${pid}" != "${managed_pid}" ]]; then
            echo "[INFO] Matching unmanaged Splunk Web port-forward detected: ${pid}"
            splunk_web_forward_stop_pid "${pid}"
            stopped=1
        fi
    done < <(splunk_web_forward_find_legacy_pids)

    sleep 1

    local listening_pids=""
    listening_pids="$(splunk_web_forward_listener_pids)"

    if [[ -n "${listening_pids}" ]]; then
        echo "[ERROR] Splunk Web port ${SPLUNK_WEB_LOCAL_PORT} is still listening"
        echo "[INFO] Listener PID(s): ${listening_pids}"
        return 1
    fi

    if (( stopped == 1 )); then
        echo "[OK] Splunk Web forwarding stopped"
    else
        echo "[OK] No Splunk Web forwarding process required cleanup"
    fi
}

splunk_web_forward_start() {
    splunk_web_forward_init

    mkdir -p "${SPLUNK_STATE_DIR}"

    echo "[INFO] Starting Splunk Web port-forward"
    echo "[INFO] localhost:${SPLUNK_WEB_LOCAL_PORT} -> ${SPLUNK_WEB_SERVICE}:${SPLUNK_WEB_SERVICE_PORT}"

    # dbplat-keep-forwarding: restart the tunnel whenever kubectl port-forward exits
    # (it never reconnects by itself after "lost connection to pod")
    # dbplat-forward-health: also restart it when it hangs (page stops answering)
    # runshore-forward-own-unit-v1: started by the RunShore service, it gets its own systemd
    # unit (runshore-splunk-web-access), so a RunShore restart does not stop it.
    # runshore-web-host-v1: RUNSHORE_WEB_ACCESS_ADDRESS (e.g. 0.0.0.0) lets other machines
    # open Splunk at this host's address; unset = this machine only, as before.
    # shellcheck disable=SC1091
    source "${ROOT_DIR}/platform/lib/forward_unit.sh"
    local pid
    pid="$(KEEP_FORWARDING_CHECK_URL="http://localhost:${SPLUNK_WEB_LOCAL_PORT}/" \
        FORWARD_UNIT_ENV="KEEP_FORWARDING_CHECK_URL KEEP_FORWARDING_CHECK_EVERY" \
        forward_unit_start runshore-splunk-web-access "${SPLUNK_WEB_LOG_FILE}" -- \
        bash "${ROOT_DIR}/platform/lib/keep_forwarding.sh" kubectl port-forward \
        -n "${SPLUNK_NAMESPACE}" \
        ${RUNSHORE_WEB_ACCESS_ADDRESS:+--address "${RUNSHORE_WEB_ACCESS_ADDRESS}"} \
        "svc/${SPLUNK_WEB_SERVICE}" \
        "${SPLUNK_WEB_LOCAL_PORT}:${SPLUNK_WEB_SERVICE_PORT}")"

    printf '%s\n' "${pid}" > "${SPLUNK_WEB_PID_FILE}"

    sleep 2

    if ! splunk_web_forward_process_alive "${pid}"; then
        echo "[ERROR] Splunk Web port-forward exited immediately"
        cat "${SPLUNK_WEB_LOG_FILE}" 2>/dev/null || true
        rm -f "${SPLUNK_WEB_PID_FILE}"
        return 1
    fi

    if ! splunk_web_forward_matches "${pid}"; then
        echo "[ERROR] PID ${pid} is not the expected Splunk Web port-forward"
        splunk_web_forward_stop_pid "${pid}"
        rm -f "${SPLUNK_WEB_PID_FILE}"
        return 1
    fi

    echo "[OK] Splunk Web port-forward started"
    echo "[OK] PID: ${pid}"
}

splunk_web_forward_ensure() {
    splunk_web_forward_init

    local pid=""
    local http_status=""

    mkdir -p "${SPLUNK_STATE_DIR}"

    pid="$(splunk_web_forward_pid || true)"

    if [[ -n "${pid}" ]] &&
       splunk_web_forward_process_alive "${pid}" &&
       splunk_web_forward_matches "${pid}"
    then
        if http_status="$(splunk_web_forward_health)"; then
            echo "[OK] Splunk Web forwarding healthy"
            echo "[OK] PID: ${pid}"
            echo "[OK] HTTP: ${http_status}"
            echo "[OK] URL: ${SPLUNK_WEB_URL}"
            return 0
        fi

        echo "[WARN] Splunk Web forwarder is alive but unhealthy"
        splunk_web_forward_stop_pid "${pid}"
        rm -f "${SPLUNK_WEB_PID_FILE}"
    elif [[ -n "${pid}" ]]; then
        echo "[INFO] Stored Splunk Web forwarder is stale"
        splunk_web_forward_stop_pid "${pid}" || true
        rm -f "${SPLUNK_WEB_PID_FILE}"
    fi

    while IFS= read -r pid; do
        [[ -n "${pid}" ]] || continue
        echo "[INFO] Removing stale/unmanaged Splunk Web forwarder PID ${pid}"
        splunk_web_forward_stop_pid "${pid}"
    done < <(splunk_web_forward_find_legacy_pids)

    splunk_web_forward_start

    for _ in {1..20}; do
        if http_status="$(splunk_web_forward_health)"; then
            local running_pid
            running_pid="$(splunk_web_forward_pid || true)"

            echo "[OK] Splunk Web forwarding healthy"
            echo "[OK] PID: ${running_pid:-unknown}"
            echo "[OK] HTTP: ${http_status}"
            echo "[OK] URL: ${SPLUNK_WEB_URL}"
            return 0
        fi

        sleep 1
    done

    echo "[ERROR] Splunk Web forwarder started but Web endpoint did not become healthy"
    echo
    echo "[INFO] Port-forward log:"
    cat "${SPLUNK_WEB_LOG_FILE}" 2>/dev/null || true

    splunk_web_forward_stop
    return 1
}
