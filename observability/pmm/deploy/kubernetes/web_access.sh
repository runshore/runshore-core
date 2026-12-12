#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# PMM Kubernetes local web access
#
# Owns the local Kubernetes PMM Server port-forward:
#
#   localhost:18443 -> svc/monitoring-service:443
#
# Commands:
#   start
#   status
#   stop
#   restart
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

PMM_NAMESPACE="${PMM_NAMESPACE:-pmm}"
PMM_SERVICE="${PMM_SERVICE:-monitoring-service}"

PMM_LOCAL_PORT="${PMM_LOCAL_PORT:-18443}"
PMM_REMOTE_PORT="${PMM_REMOTE_PORT:-443}"

PMM_WEB_URL="${PMM_WEB_URL:-https://127.0.0.1:${PMM_LOCAL_PORT}/graph/login}"

STATE_DIR="${PMM_WEB_ACCESS_STATE_DIR:-${ROOT_DIR}/runtime/state/pmm}"
PID_FILE="${STATE_DIR}/web-access.pid"
LOG_FILE="${STATE_DIR}/web-access.log"

COMMAND="${1:-start}"

###############################################################################
# Requirements
###############################################################################

require_commands() {
    local command

    for command in kubectl lsof ps kill curl; do
        if ! command -v "${command}" >/dev/null 2>&1; then
            echo "[ERROR] Required command not found: ${command}"
            exit 1
        fi
    done
}

###############################################################################
# Kubernetes context
###############################################################################

resolve_kube_context() {
    if [[ -n "${KUBE_CONTEXT:-}" ]]; then
        printf '%s\n' "${KUBE_CONTEXT}"
        return 0
    fi

    local platform_env="${ROOT_DIR}/shared/env/platform.env"
    local scope_env="${ROOT_DIR}/shared/env/resolve_scope.sh"

    [[ -f "${scope_env}" ]] || {
        echo "[ERROR] Missing scope resolver:"
        echo "        ${scope_env}"
        exit 1
    }

    if [[ -n "${SCOPE:-}" ]]; then
        source "${scope_env}"
    elif [[ -f "${platform_env}" ]]; then
        source "${platform_env}"
    fi

    if [[ -n "${KUBE_CONTEXT:-}" ]]; then
        printf '%s\n' "${KUBE_CONTEXT}"
        return 0
    fi

    kubectl config current-context
}

KUBE_CONTEXT="$(resolve_kube_context)"

###############################################################################
# State helpers
###############################################################################

mkdir -p "${STATE_DIR}"

read_pid() {
    if [[ -f "${PID_FILE}" ]]; then
        cat "${PID_FILE}"
    fi
}

remove_pid() {
    rm -f "${PID_FILE}"
}

write_pid() {
    printf '%s\n' "$1" > "${PID_FILE}"
}

process_matches() {
    local pid="$1"
    local command_line

    [[ "${pid}" =~ ^[0-9]+$ ]] || return 1
    kill -0 "${pid}" 2>/dev/null || return 1

    command_line="$(
        ps -p "${pid}" -o command= 2>/dev/null || true
    )"

    [[ "${command_line}" == *"kubectl"* ]] &&
    [[ "${command_line}" == *"port-forward"* ]] &&
    [[ "${command_line}" == *"svc/${PMM_SERVICE}"* ]] &&
    [[ "${command_line}" == *"${PMM_LOCAL_PORT}:${PMM_REMOTE_PORT}"* ]]
}

port_is_listening() {
    lsof -nP \
        -iTCP:"${PMM_LOCAL_PORT}" \
        -sTCP:LISTEN \
        >/dev/null 2>&1
}

# dbplat-pmm-same-tunnel: the PMM page is often opened BEFORE deploy (to make
# the token in ADMIN), e.g. with tools/pmm_start.sh. That is the same tunnel
# (kubectl port-forward svc/monitoring-service 18443:443) but without the
# restart-on-failure, so it is replaced, not refused. Any other program on the
# port is never touched.
same_tunnel_pids() {
    local pid
    for pid in $(lsof -nP -t -iTCP:"${PMM_LOCAL_PORT}" -sTCP:LISTEN 2>/dev/null | sort -u || true); do
        if process_matches "${pid}"; then
            printf '%s\n' "${pid}"
        fi
    done
}

stop_same_tunnel() {
    local pids pid parent i
    pids="$(same_tunnel_pids || true)"
    [[ -n "${pids}" ]] || return 0
    for pid in ${pids}; do
        echo "[INFO] Port ${PMM_LOCAL_PORT} has a PMM port-forward from outside DEPLOY (PID ${pid}) -- replacing it with the self-restarting one"
        parent="$(ps -p "${pid}" -o ppid= 2>/dev/null | tr -d ' ' || true)"
        if [[ -n "${parent}" ]] &&
           ps -p "${parent}" -o command= 2>/dev/null | grep -q 'keep_forwarding.sh' &&
           process_matches "${parent}"
        then
            kill -TERM "${parent}" 2>/dev/null || true
        fi
        kill -TERM "${pid}" 2>/dev/null || true
    done
    for i in {1..20}; do
        [[ -n "$(same_tunnel_pids || true)" ]] || return 0
        sleep 0.25
    done
    for pid in $(same_tunnel_pids || true); do
        kill -KILL "${pid}" 2>/dev/null || true
    done
    sleep 0.5
}

validate_pmm_service() {
    kubectl \
        --context "${KUBE_CONTEXT}" \
        -n "${PMM_NAMESPACE}" \
        get svc "${PMM_SERVICE}" \
        >/dev/null
}

###############################################################################
# Status
###############################################################################

status_command() {
    local pid

    pid="$(read_pid || true)"

    if [[ -n "${pid}" ]] && process_matches "${pid}" && port_is_listening
    then
        echo
        echo "=================================================="
        echo " PMM WEB ACCESS STATUS"
        echo "=================================================="
        echo
        echo "Status             : RUNNING"
        echo "PID                : ${pid}"
        echo "Kubernetes Context : ${KUBE_CONTEXT}"
        echo "Namespace           : ${PMM_NAMESPACE}"
        echo "Service             : ${PMM_SERVICE}"
        echo "Local Port          : ${PMM_LOCAL_PORT}"
        echo "Remote Port         : ${PMM_REMOTE_PORT}"
        echo "PMM URL             : ${PMM_WEB_URL}"
        echo "Log File            : ${LOG_FILE}"
        echo

        return 0
    fi

    remove_pid

    echo
    echo "=================================================="
    echo " PMM WEB ACCESS STATUS"
    echo "=================================================="
    echo
    echo "Status             : STOPPED"
    echo "Kubernetes Context : ${KUBE_CONTEXT}"
    echo "Namespace           : ${PMM_NAMESPACE}"
    echo "Service             : ${PMM_SERVICE}"
    echo "Local Port          : ${PMM_LOCAL_PORT}"
    echo "PMM URL             : ${PMM_WEB_URL}"
    echo

    return 1
}

###############################################################################
# Stop
###############################################################################

stop_command() {
    local pid
    local i

    pid="$(read_pid || true)"

    if [[ -z "${pid}" ]]; then
        stop_same_tunnel
        return 0
    fi

    if process_matches "${pid}"
    then
        echo "[INFO] Stopping PMM port-forward PID ${pid}..."
        kill -TERM "${pid}" 2>/dev/null || true

        for i in {1..20}; do
            if ! kill -0 "${pid}" 2>/dev/null
            then
                break
            fi

            sleep 0.25
        done

        if kill -0 "${pid}" 2>/dev/null
        then
            echo "[WARN] PMM port-forward did not stop cleanly; sending SIGKILL..."
            kill -KILL "${pid}" 2>/dev/null || true
        fi
    fi

    remove_pid
    stop_same_tunnel

    echo "[OK] PMM local web access stopped."
}

###############################################################################
# Start
###############################################################################

start_command() {
    local existing_pid
    local new_pid
    local i

    validate_pmm_service

    existing_pid="$(read_pid || true)"

    if [[ -n "${existing_pid}" ]] &&
       process_matches "${existing_pid}"
    then
        if port_is_listening
        then
            echo "[OK] PMM local web access already running."
            echo "[INFO] URL: ${PMM_WEB_URL}"
            return 0
        fi

        echo "[WARN] PMM port-forward process exists but local port is not listening."
        stop_command
    else
        remove_pid
    fi

    if port_is_listening
    then
        stop_same_tunnel
    fi

    if port_is_listening
    then
        echo "[ERROR] Local port ${PMM_LOCAL_PORT} is already in use."
        echo "[ERROR] Refusing to terminate an unrelated process."
        echo
        lsof -nP -iTCP:"${PMM_LOCAL_PORT}" -sTCP:LISTEN || true
        exit 1
    fi

    : > "${LOG_FILE}"

    echo "[INFO] Starting PMM local port-forward..."
    echo "[INFO] Context : ${KUBE_CONTEXT}"
    echo "[INFO] Service : ${PMM_NAMESPACE}/${PMM_SERVICE}"
    echo "[INFO] Access  : ${PMM_LOCAL_PORT}:${PMM_REMOTE_PORT}"

    # dbplat-keep-forwarding: restart the tunnel whenever kubectl port-forward exits
    # dbplat-forward-health: also restart it when it hangs (page stops answering)
    # runshore-forward-own-unit-v1: started by the RunShore service, it gets its own systemd
    # unit (runshore-pmm-web-access), so a RunShore restart does not stop it.
    # runshore-web-host-v1: RUNSHORE_WEB_ACCESS_ADDRESS (e.g. 0.0.0.0) lets other machines
    # open PMM at this host's address; unset = this machine only, as before.
    # shellcheck disable=SC1091
    source "${ROOT_DIR}/platform/lib/forward_unit.sh"
    new_pid="$(KEEP_FORWARDING_CHECK_URL="https://127.0.0.1:${PMM_LOCAL_PORT}/" \
        FORWARD_UNIT_ENV="KEEP_FORWARDING_CHECK_URL KEEP_FORWARDING_CHECK_EVERY" \
        forward_unit_start runshore-pmm-web-access "${LOG_FILE}" -- \
        bash "${ROOT_DIR}/platform/lib/keep_forwarding.sh" kubectl \
        --context "${KUBE_CONTEXT}" \
        -n "${PMM_NAMESPACE}" \
        port-forward \
        ${RUNSHORE_WEB_ACCESS_ADDRESS:+--address "${RUNSHORE_WEB_ACCESS_ADDRESS}"} \
        "svc/${PMM_SERVICE}" \
        "${PMM_LOCAL_PORT}:${PMM_REMOTE_PORT}")"
    write_pid "${new_pid}"

    for i in {1..40}; do
        if ! kill -0 "${new_pid}" 2>/dev/null
        then
            echo "[ERROR] PMM port-forward exited during startup."
            echo "[ERROR] Log:"
            cat "${LOG_FILE}" || true
            remove_pid
            exit 1
        fi

        if port_is_listening
        then
            break
        fi

        sleep 0.25
    done

    if ! port_is_listening
    then
        echo "[ERROR] PMM local port ${PMM_LOCAL_PORT} did not become ready."
        echo "[ERROR] Log:"
        cat "${LOG_FILE}" || true
        stop_command
        exit 1
    fi

    for i in {1..20}; do
        if curl \
            --silent \
            --show-error \
            --insecure \
            --output /dev/null \
            --write-out '%{http_code}' \
            "${PMM_WEB_URL}" |
            grep -Eq '^[2345][0-9][0-9]$'
        then
            break
        fi

        sleep 0.25
    done

    echo
    echo "=================================================="
    echo " PMM LOCAL WEB ACCESS READY"
    echo "=================================================="
    echo
    echo "URL                 : ${PMM_WEB_URL}"
    echo "PID                 : ${new_pid}"
    echo "Local Port          : ${PMM_LOCAL_PORT}"
    echo "Remote Port         : ${PMM_REMOTE_PORT}"
    echo "Kubernetes Context  : ${KUBE_CONTEXT}"
    echo "Namespace            : ${PMM_NAMESPACE}"
    echo "Service              : ${PMM_SERVICE}"
    echo "Log File             : ${LOG_FILE}"
    echo

    return 0
}

###############################################################################
# Main
###############################################################################

require_commands

case "${COMMAND}" in
    start)
        start_command
        ;;

    status)
        status_command
        ;;

    stop)
        stop_command
        ;;

    restart)
        stop_command
        start_command
        ;;

    *)
        echo "[ERROR] Unknown command: ${COMMAND}"
        echo
        echo "Usage: $0 {start|status|stop|restart}"
        exit 1
        ;;
esac
