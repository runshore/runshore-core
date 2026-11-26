#!/usr/bin/env bash

set -euo pipefail

PORT="18000"
PID_FILE="${TMPDIR:-/tmp}/splunk-port-forward.pid"
LOG_FILE="${TMPDIR:-/tmp}/splunk-port-forward.log"

DOCKER_CONTAINER="splunk-assessment"
K8S_NAMESPACE="splunk"
K8S_SECRET="splunk-s1-standalone-secret-v1"
K8S_SERVICE="splunk-s1-standalone-service"

detect_scope() {
    if [[ -n "${SCOPE:-}" ]]; then
        case "${SCOPE}" in
            docker) echo "docker"; return ;;
            kubernetes) echo "kubernetes"; return ;;
            *) echo "[ERROR] Unsupported SCOPE override: ${SCOPE}" >&2; exit 1 ;;
        esac
    fi

    if docker inspect "${DOCKER_CONTAINER}" >/dev/null 2>&1; then
        echo "docker"
        return
    fi

    if kubectl get svc "${K8S_SERVICE}" -n "${K8S_NAMESPACE}" >/dev/null 2>&1; then
        echo "kubernetes"
        return
    fi

    echo "[ERROR] Could not detect Splunk scope. Set SCOPE=docker or SCOPE=kubernetes explicitly." >&2
    exit 1
}

get_password_docker() {
    docker inspect "${DOCKER_CONTAINER}" \
        --format '{{range .Config.Env}}{{println .}}{{end}}' |
        grep '^SPLUNK_PASSWORD=' |
        cut -d= -f2-
}

get_password_kubernetes() {
    kubectl get secret -n "${K8S_NAMESPACE}" "${K8S_SECRET}" \
        -o jsonpath='{.data.password}' | base64 -d
}

stop_process() {
    local pids
    pids="$(lsof -ti :"${PORT}" 2>/dev/null || true)"
    if [[ -z "${pids}" ]]; then
        rm -f "${PID_FILE}"
        return 0
    fi
    echo "[INFO] Killing process(es) using port ${PORT}: ${pids}"
    kill ${pids} 2>/dev/null || true
    sleep 1
    pids="$(lsof -ti :"${PORT}" 2>/dev/null || true)"
    if [[ -n "${pids}" ]]; then
        echo "[INFO] Force-killing process(es): ${pids}"
        kill -9 ${pids} 2>/dev/null || true
    fi
    rm -f "${PID_FILE}"
}

start() {
    local scope
    scope="$(detect_scope)"
    echo "[INFO] Detected scope: ${scope}"

    if [[ "${scope}" == "docker" ]]; then
        if ! docker inspect "${DOCKER_CONTAINER}" --format '{{.State.Running}}' 2>/dev/null | grep -q true; then
            echo "[ERROR] Splunk container '${DOCKER_CONTAINER}' is not running."
            exit 1
        fi
        local password
        password="$(get_password_docker)"
        echo
        echo "=================================================="
        echo " SPLUNK (docker)"
        echo "=================================================="
        echo "STATUS      : RUNNING"
        echo "URL         : http://localhost:${PORT}"
        echo "SPLUNK_PASS : ${password}"
        echo "=================================================="
        return 0
    fi

    echo "[INFO] Cleaning port ${PORT}..."
    stop_process
    echo "[INFO] Starting Splunk port-forward..."
    kubectl port-forward -n "${K8S_NAMESPACE}" "svc/${K8S_SERVICE}" "${PORT}:8000" \
        >"${LOG_FILE}" 2>&1 &
    local pid=$!
    echo "${pid}" > "${PID_FILE}"
    sleep 2
    if ! kill -0 "${pid}" 2>/dev/null; then
        echo "[ERROR] Splunk port-forward failed to start"
        cat "${LOG_FILE}" 2>/dev/null || true
        rm -f "${PID_FILE}"
        exit 1
    fi
    local password
    password="$(get_password_kubernetes)"
    echo
    echo "=================================================="
    echo " SPLUNK (kubernetes)"
    echo "=================================================="
    echo "STATUS      : RUNNING"
    echo "PID         : ${pid}"
    echo "URL         : http://localhost:${PORT}"
    echo "SPLUNK_PASS : ${password}"
    echo "=================================================="
}

stop() {
    local scope
    scope="$(detect_scope)"
    if [[ "${scope}" == "docker" ]]; then
        echo "[INFO] Docker scope: nothing to stop here (no local port-forward process for Docker)."
        return 0
    fi
    echo "[INFO] Stopping Splunk port-forward..."
    stop_process
    echo "[OK] Splunk stopped"
}

status() {
    local scope
    scope="$(detect_scope)"
    echo
    echo "=================================================="
    echo " SPLUNK STATUS (${scope})"
    echo "=================================================="

    if [[ "${scope}" == "docker" ]]; then
        local running
        running="$(docker inspect "${DOCKER_CONTAINER}" --format '{{.State.Running}}' 2>/dev/null || echo false)"
        if [[ "${running}" != "true" ]]; then
            echo "STATUS      : STOPPED"
            echo "=================================================="
            return 0
        fi
        local password
        password="$(get_password_docker)"
        echo "STATUS      : RUNNING"
        echo "URL         : http://localhost:${PORT}"
        echo "SPLUNK_PASS : ${password}"
        echo "=================================================="
        return 0
    fi

    local pids
    pids="$(lsof -ti :"${PORT}" 2>/dev/null || true)"
    if [[ -z "${pids}" ]]; then
        echo "STATUS      : STOPPED"
        echo "PORT        : ${PORT}"
        echo "URL         : http://localhost:${PORT}"
        echo "=================================================="
        return 0
    fi
    local password
    password="$(get_password_kubernetes)"
    echo "STATUS      : RUNNING"
    echo "PID         : ${pids}"
    echo "PORT        : ${PORT}"
    echo "URL         : http://localhost:${PORT}"
    echo "SPLUNK_PASS : ${password}"
    echo "=================================================="
}

case "${1:-}" in
    start) start ;;
    stop) stop ;;
    status) status ;;
    *)
        echo "Usage: $0 {start|stop|status}"
        echo "Optional: SCOPE=docker|kubernetes|vm $0 {start|stop|status}"
        exit 1
        ;;
esac
