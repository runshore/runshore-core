#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

BACKEND_DIR="$ROOT/ui/backend"
FRONTEND_DIR="$ROOT/ui/frontend"
BACKEND_BIN="$BACKEND_DIR/database-assessment-platform"

RUNTIME="$ROOT/tools/runtime"
BACKEND_PID="$RUNTIME/backend.pid"
FRONTEND_PID="$RUNTIME/frontend.pid"

BACKEND_LOG="$RUNTIME/backend.log"
FRONTEND_LOG="$RUNTIME/frontend.log"

BACKEND_PORT="${BACKEND_PORT:-8080}"
FRONTEND_PORT="${FRONTEND_PORT:-5173}"

mkdir -p "$RUNTIME"

usage() {
    cat <<EOF
Usage:
  ./tools/rebuild.sh [action]
  ./tools/rebuild.sh <backend|frontend> [action]

Actions:
  start
  stop
  restart
  status
  rebuild

Options:
  -h, --help    Show usage
EOF
}

if [[ $# -eq 0 ]]; then
    echo "Add -h for usage"
    exit 0
fi

case "$1" in
    -h|--help)
        usage
        exit 0
        ;;
esac

die() {
    echo "ERROR: $*" >&2
    exit 1
}

port_pid() {
    lsof -tiTCP:"$1" -sTCP:LISTEN 2>/dev/null || true
}

kill_port() {
    local port="$1"
    local pid

    pid="$(port_pid "$port")"

    if [[ -n "$pid" ]]; then
        kill -9 $pid 2>/dev/null || true
    fi
}

running() {
    local pid_file="$1"
    local pid

    [[ -f "$pid_file" ]] || return 1

    pid="$(cat "$pid_file" 2>/dev/null || true)"
    [[ "$pid" =~ ^[0-9]+$ ]] || return 1

    kill -0 "$pid" 2>/dev/null
}

start_backend() {
    if running "$BACKEND_PID"; then
        return 0
    fi

    kill_port "$BACKEND_PORT"

    [[ -x "$BACKEND_BIN" ]] ||
        die "Backend binary not found: $BACKEND_BIN"

    (
        cd "$BACKEND_DIR"
        nohup env \
            PORT="$BACKEND_PORT" \
            "$BACKEND_BIN" \
            >"$BACKEND_LOG" 2>&1 &
        echo $! >"$BACKEND_PID"
    )
}

start_frontend() {
    if running "$FRONTEND_PID"; then
        return 0
    fi

    kill_port "$FRONTEND_PORT"

    (
        cd "$FRONTEND_DIR"
        nohup npm run dev -- \
            --host 127.0.0.1 \
            --port "$FRONTEND_PORT" \
            >"$FRONTEND_LOG" 2>&1 &
        echo $! >"$FRONTEND_PID"
    )
}

stop_backend() {
    kill_port "$BACKEND_PORT"
    rm -f "$BACKEND_PID"
}

stop_frontend() {
    kill_port "$FRONTEND_PORT"
    rm -f "$FRONTEND_PID"
}

status_backend() {
    if [[ -n "$(port_pid "$BACKEND_PORT")" ]]; then
        echo "backend: running"
    else
        echo "backend: stopped"
    fi
}

status_frontend() {
    if [[ -n "$(port_pid "$FRONTEND_PORT")" ]]; then
        echo "frontend: running"
    else
        echo "frontend: stopped"
    fi
}

rebuild_backend() {
    stop_backend

    (
        cd "$BACKEND_DIR"
        go build -o "$BACKEND_BIN" .
    )

    start_backend
}

rebuild_frontend() {
    stop_frontend

    (
        cd "$FRONTEND_DIR"
        npm run build
    )

    start_frontend
}

action_backend() {
    case "$1" in
        start)
            start_backend
            ;;
        stop)
            stop_backend
            ;;
        restart)
            stop_backend
            start_backend
            ;;
        status)
            status_backend
            ;;
        rebuild)
            rebuild_backend
            ;;
        *)
            die "Invalid action: $1"
            ;;
    esac
}

action_frontend() {
    case "$1" in
        start)
            start_frontend
            ;;
        stop)
            stop_frontend
            ;;
        restart)
            stop_frontend
            start_frontend
            ;;
        status)
            status_frontend
            ;;
        rebuild)
            rebuild_frontend
            ;;
        *)
            die "Invalid action: $1"
            ;;
    esac
}

action_both() {
    case "$1" in
        start)
            start_backend
            start_frontend
            ;;
        stop)
            stop_frontend
            stop_backend
            ;;
        restart)
            stop_frontend
            stop_backend
            start_backend
            start_frontend
            ;;
        status)
            status_backend
            status_frontend
            ;;
        rebuild)
            rebuild_backend
            rebuild_frontend
            ;;
        *)
            die "Invalid action: $1"
            ;;
    esac
}

if [[ $# -eq 1 ]]; then
    action_both "$1"
elif [[ $# -eq 2 ]]; then
    case "$1" in
        backend)
            action_backend "$2"
            ;;
        frontend)
            action_frontend "$2"
            ;;
        *)
            die "Invalid target: $1"
            ;;
    esac
else
    die "Invalid arguments"
fi
