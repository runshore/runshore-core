#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# PMM local port-forward service controller
#
# Commands:
#   start       Start PMM port-forward in the background
#   status      Show PMM port-forward status
#   stop        Stop PMM port-forward
#   restart     Stop and start PMM port-forward
#
# Options:
#   -p, --password   Retrieve and display PMM admin password from Kubernetes
#                    Secret pmm-secret.
#   -f, --force      Force restart an existing PMM port-forward.
#   -h, --help       Show help.
#
# Environment:
#   SCOPE
#   PMM_NAMESPACE
#   PMM_SERVICE
#   PMM_PORT
#   PMM_REMOTE_PORT
#   PMM_ADMIN_USER
#
# Default local port:
#   18443
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# FIX: previously hardcoded KUBE_CONTEXT="${KUBE_CONTEXT:-lima-k8s-admin@lima-k8s}"
# here -- a local default completely disconnected from the canonical
# scope table every other script in this repo now resolves against.
# That meant this script could silently target Lima's cluster while
# every other tool in a session (deploy.sh, registration scripts) was
# correctly operating against Minikube -- the same class of bug
# resolve_scope.sh's own header comments warn about. Now requires the
# caller to set SCOPE explicitly, e.g. `SCOPE=kubernetes ./pmm_start.sh`,
# and resolves KUBE_CONTEXT from shared/config/scopes.json, the same
# table deploy.sh and proxy.js use. No more drift between what a client
# selected as their cluster and what this script talks to.
source "${ROOT_DIR}/shared/env/resolve_scope.sh"

if [[ -z "${KUBE_CONTEXT}" ]]; then
    echo "[FATAL] pmm_start.sh: SCOPE=\"${SCOPE}\" has no associated Kubernetes context." >&2
    echo "        This script requires a kube-context-bearing scope" >&2
    echo "        (e.g. kubernetes, aws, azure, gcp) -- not docker." >&2
    exit 1
fi

PMM_NAMESPACE="${PMM_NAMESPACE:-pmm}"
PMM_SERVICE="${PMM_SERVICE:-monitoring-service}"

PMM_PORT="${PMM_PORT:-18443}"
PMM_REMOTE_PORT="${PMM_REMOTE_PORT:-443}"

PMM_ADMIN_USER="${PMM_ADMIN_USER:-admin}"

PMM_ADMIN_URL="https://127.0.0.1:${PMM_PORT}"

STATE_DIR="${PMM_STATE_DIR:-${SCRIPT_DIR}/.pmm}"

PID_FILE="${STATE_DIR}/port-forward.pid"
LOG_FILE="${STATE_DIR}/port-forward.log"

COMMAND="start"
SHOW_PASSWORD=false
FORCE=false

###############################################################################
# Usage
###############################################################################

usage() {
    cat <<HELP
Usage: SCOPE=<scope> $0 [command] [options]

Commands:
  start              Start PMM port-forward in the background.
  status             Show PMM port-forward status.
  stop               Stop PMM port-forward.
  restart            Stop and start PMM port-forward.

Options:
  -p, --password     Retrieve and display the PMM admin password from the
                     Kubernetes Secret '${PMM_NAMESPACE}/pmm-secret'.
  -f, --force        Force restart an existing PMM port-forward.
  -h, --help         Show this help.

Behaviour:
  Running '$0' defaults to 'start'.

  Starting an already-running PMM port-forward is idempotent and does not
  create a duplicate process.

  '--force' terminates the existing PMM port-forward and starts a new one.

  '-p' controls password DISPLAY only. The password is retrieved from the
  Kubernetes Secret and is never required for the port-forward itself.

Environment:
  SCOPE            Required. One of: kubernetes, aws, azure, gcp.
                   Resolved via shared/config/scopes.json to determine
                   KUBE_CONTEXT -- docker is not valid here (no kube
                   context).
  PMM_PORT         Local listening port. Default: 18443.
  PMM_REMOTE_PORT  Kubernetes PMM service port. Default: 443.
  PMM_NAMESPACE    Kubernetes namespace. Default: pmm.
  PMM_SERVICE      Kubernetes service. Default: monitoring-service.

State:
  PID file: ${PID_FILE}
  Log file: ${LOG_FILE}
HELP
}

###############################################################################
# Argument parsing
###############################################################################

while [[ $# -gt 0 ]]; do
    case "$1" in
        start)
            COMMAND="start"
            ;;
        status)
            COMMAND="status"
            ;;
        stop)
            COMMAND="stop"
            ;;
        restart)
            COMMAND="restart"
            ;;
        -p|--password)
            SHOW_PASSWORD=true
            ;;
        -f|--force)
            FORCE=true
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "[ERROR] Unknown argument: $1"
            echo
            usage
            exit 1
            ;;
    esac

    shift
done

###############################################################################
# Prerequisites
###############################################################################

require_commands() {
    local command

    for command in kubectl lsof ps kill; do
        if ! command -v "${command}" >/dev/null 2>&1; then
            echo "[ERROR] Required command not found: ${command}"
            exit 1
        fi
    done
}

require_kubernetes() {
    if ! kubectl --context="${KUBE_CONTEXT}" \
        get namespace "${PMM_NAMESPACE}" >/dev/null 2>&1; then

        echo "[ERROR] Kubernetes namespace '${PMM_NAMESPACE}' is unavailable"
        echo "[INFO] Kubernetes context: ${KUBE_CONTEXT}"
        exit 1
    fi

    if ! kubectl --context="${KUBE_CONTEXT}" \
        -n "${PMM_NAMESPACE}" \
        get svc "${PMM_SERVICE}" >/dev/null 2>&1; then

        echo "[ERROR] PMM service '${PMM_SERVICE}' was not found"
        exit 1
    fi
}

###############################################################################
# PMM password
###############################################################################

get_pmm_password() {
    local password

    password="$(
        kubectl --context="${KUBE_CONTEXT}" \
            -n "${PMM_NAMESPACE}" \
            get secret pmm-secret \
            -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' |
        base64 --decode
    )"

    if [[ -z "${password}" ]]; then
        echo "[ERROR] PMM Admin password could not be retrieved"
        exit 1
    fi

    printf '%s' "${password}"
}

###############################################################################
# Process identification
###############################################################################

process_is_pmm_port_forward() {
    local pid="$1"
    local command_line

    if ! kill -0 "${pid}" 2>/dev/null; then
        return 1
    fi

    command_line="$(ps -p "${pid}" -o command= 2>/dev/null || true)"

    [[ "${command_line}" == *"kubectl"* ]] &&
    [[ "${command_line}" == *"port-forward"* ]] &&
    [[ "${command_line}" == *"svc/${PMM_SERVICE}"* ]] &&
    [[ "${command_line}" == *"${PMM_PORT}:${PMM_REMOTE_PORT}"* ]]
}

find_pmm_port_forward_pids() {
    local pid

    while read -r pid; do
        [[ -z "${pid}" ]] && continue

        if process_is_pmm_port_forward "${pid}"; then
            printf '%s\n' "${pid}"
        fi
    done < <(
        lsof -nP \
            -iTCP:"${PMM_PORT}" \
            -sTCP:LISTEN \
            -t 2>/dev/null |
        sort -u
    )
}

###############################################################################
# PID file
###############################################################################

read_pid_file() {
    if [[ -f "${PID_FILE}" ]]; then
        cat "${PID_FILE}"
    fi
}

write_pid_file() {
    local pid="$1"

    mkdir -p "${STATE_DIR}"
    printf '%s\n' "${pid}" > "${PID_FILE}"
}

remove_pid_file() {
    rm -f "${PID_FILE}"
}

###############################################################################
# Status
###############################################################################

status_command() {
    local pid
    local pids=()

    if [[ -f "${PID_FILE}" ]]; then
        pid="$(read_pid_file)"

        if [[ -n "${pid}" ]] &&
           process_is_pmm_port_forward "${pid}"; then

            echo
            echo "=================================================="
            echo " PMM PORT-FORWARD STATUS"
            echo "=================================================="
            echo
            echo "Status             : RUNNING"
            echo "PID                : ${pid}"
            echo "PMM Admin User     : ${PMM_ADMIN_USER}"
            echo "PMM Admin URL      : ${PMM_ADMIN_URL}"
            echo "Local Port         : ${PMM_PORT}"
            echo "Remote Port        : ${PMM_REMOTE_PORT}"
            echo "Kubernetes Context : ${KUBE_CONTEXT}"
            echo "PMM Namespace      : ${PMM_NAMESPACE}"
            echo "PMM Service        : ${PMM_SERVICE}"
            echo "Log File           : ${LOG_FILE}"
            echo

            return 0
        fi

        remove_pid_file
    fi

    while read -r pid; do
        [[ -z "${pid}" ]] && continue
        pids+=("${pid}")
    done < <(find_pmm_port_forward_pids)

    if (( ${#pids[@]} > 0 )); then
        write_pid_file "${pids[0]}"

        echo
        echo "=================================================="
        echo " PMM PORT-FORWARD STATUS"
        echo "=================================================="
        echo
        echo "Status             : RUNNING"
        echo "PID                : ${pids[0]}"
        echo "PMM Admin User     : ${PMM_ADMIN_USER}"
        echo "PMM Admin URL      : ${PMM_ADMIN_URL}"
        echo "Local Port         : ${PMM_PORT}"
        echo "Log File           : ${LOG_FILE}"
        echo

        return 0
    fi

    echo
    echo "=================================================="
    echo " PMM PORT-FORWARD STATUS"
    echo "=================================================="
    echo
    echo "Status             : STOPPED"
    echo "PMM Admin User     : ${PMM_ADMIN_USER}"
    echo "PMM Admin URL      : ${PMM_ADMIN_URL}"
    echo "Local Port         : ${PMM_PORT}"
    echo

    return 1
}

###############################################################################
# Stop
###############################################################################

stop_command() {
    local pid
    local pids=()

    if [[ -f "${PID_FILE}" ]]; then
        pid="$(read_pid_file)"

        if [[ -n "${pid}" ]] &&
           process_is_pmm_port_forward "${pid}"; then

            pids+=("${pid}")
        else
            remove_pid_file
        fi
    fi

    while read -r pid; do
        [[ -z "${pid}" ]] && continue

        local already_found=false
        local existing_pid

        for existing_pid in "${pids[@]:-}"; do
            if [[ "${existing_pid}" == "${pid}" ]]; then
                already_found=true
                break
            fi
        done

        if [[ "${already_found}" == false ]]; then
            pids+=("${pid}")
        fi
    done < <(find_pmm_port_forward_pids)

    if (( ${#pids[@]} == 0 )); then
        remove_pid_file
        echo "[INFO] PMM port-forward is not running"
        return 0
    fi

    for pid in "${pids[@]}"; do
        echo "[INFO] Stopping PMM port-forward PID ${pid}"

        if kill "${pid}" 2>/dev/null; then
            :
        else
            if kill -0 "${pid}" 2>/dev/null; then
                echo "[ERROR] Failed to stop PMM port-forward PID ${pid}"
                exit 1
            fi
        fi
    done

    for _ in {1..20}; do
        if ! find_pmm_port_forward_pids | grep -q .; then
            break
        fi

        sleep 0.25
    done

    if find_pmm_port_forward_pids | grep -q .; then
        echo "[ERROR] PMM port-forward is still running"
        exit 1
    fi

    remove_pid_file

    echo "[OK] PMM port-forward stopped"
}

###############################################################################
# Start
###############################################################################

start_command() {
    local existing_pid
    local password=""
    local new_pid

    existing_pid="$(
        find_pmm_port_forward_pids |
        head -n 1
    )"

    if [[ -n "${existing_pid}" ]]; then
        write_pid_file "${existing_pid}"

        echo
        echo "=================================================="
        echo " PMM PORT-FORWARD ALREADY RUNNING"
        echo "=================================================="
        echo
        echo "PID                : ${existing_pid}"
        echo "PMM Admin User     : ${PMM_ADMIN_USER}"
        echo "PMM Admin URL      : ${PMM_ADMIN_URL}"
        echo "Local Port         : ${PMM_PORT}"
        echo

        if [[ "${SHOW_PASSWORD}" == true ]]; then
            password="$(get_pmm_password)"
            echo "PMM Admin Password : ${password}"
            echo
        fi

        if [[ "${FORCE}" != true ]]; then
            echo "[INFO] No new process started."
            echo "[INFO] Use '$0 restart' or '$0 --force' to replace it."
            echo
            return 0
        fi

        echo "[WARN] --force specified."
        echo "[INFO] Replacing existing PMM port-forward..."

        stop_command
    fi

    if lsof -nP \
        -iTCP:"${PMM_PORT}" \
        -sTCP:LISTEN >/dev/null 2>&1; then

        echo "[ERROR] Local port ${PMM_PORT} is already in use"
        echo "[ERROR] The process is not recognised as this PMM port-forward"
        echo "[ERROR] Refusing to terminate an unrelated process"
        echo
        echo "[INFO] Inspect it with:"
        echo "       lsof -nP -iTCP:${PMM_PORT}"
        exit 1
    fi

    if [[ "${SHOW_PASSWORD}" == true ]]; then
        password="$(get_pmm_password)"
    fi

    mkdir -p "${STATE_DIR}"
    : > "${LOG_FILE}"

    echo
    echo "=================================================="
    echo " PMM LOCAL ACCESS"
    echo "=================================================="
    echo
    echo "PMM Admin User     : ${PMM_ADMIN_USER}"

    if [[ "${SHOW_PASSWORD}" == true ]]; then
        echo "PMM Admin Password : ${password}"
    else
        echo "PMM Admin Password : [hidden - use -p to display]"
    fi

    echo "PMM Admin URL      : ${PMM_ADMIN_URL}"
    echo
    echo "Kubernetes Context : ${KUBE_CONTEXT}"
    echo "PMM Namespace      : ${PMM_NAMESPACE}"
    echo "PMM Service        : ${PMM_SERVICE}"
    echo "Local Port         : ${PMM_PORT}"
    echo "Remote Port        : ${PMM_REMOTE_PORT}"
    echo "Log File           : ${LOG_FILE}"
    echo
    echo "=================================================="
    echo " STARTING PMM PORT-FORWARD"
    echo "=================================================="
    echo

    kubectl \
        --context="${KUBE_CONTEXT}" \
        -n "${PMM_NAMESPACE}" \
        port-forward \
        "svc/${PMM_SERVICE}" \
        "${PMM_PORT}:${PMM_REMOTE_PORT}" \
        > "${LOG_FILE}" 2>&1 &

    new_pid=$!

    write_pid_file "${new_pid}"

    for _ in {1..20}; do
        if ! kill -0 "${new_pid}" 2>/dev/null; then
            echo "[ERROR] PMM port-forward exited during startup"
            echo "[INFO] Log:"
            cat "${LOG_FILE}"
            remove_pid_file
            exit 1
        fi

        if lsof -nP \
            -iTCP:"${PMM_PORT}" \
            -sTCP:LISTEN >/dev/null 2>&1; then

            echo "[OK] PMM port-forward started"
            echo
            echo "PID                : ${new_pid}"
            echo "PMM Admin URL      : ${PMM_ADMIN_URL}"
            echo "Local Port         : ${PMM_PORT}"
            echo
            return 0
        fi

        sleep 0.25
    done

    echo "[ERROR] PMM port-forward did not begin listening on port ${PMM_PORT}"
    echo "[INFO] Log:"
    cat "${LOG_FILE}"

    kill "${new_pid}" 2>/dev/null || true
    remove_pid_file

    exit 1
}

###############################################################################
# Restart
###############################################################################

restart_command() {
    stop_command
    start_command
}

###############################################################################
# Main
###############################################################################

require_commands

case "${COMMAND}" in
    start)
        require_kubernetes
        start_command
        ;;
    status)
        status_command
        ;;
    stop)
        stop_command
        ;;
    restart)
        require_kubernetes
        restart_command
        ;;
    *)
        echo "[ERROR] Unknown command: ${COMMAND}"
        echo
        usage
        exit 1
        ;;
esac
