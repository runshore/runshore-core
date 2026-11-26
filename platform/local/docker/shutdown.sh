#!/usr/bin/env bash
#
# Shut down the local Docker environment.
#
# Environment responsibility only:
#   - stop Docker Desktop
#
# IMPORTANT:
#   This deliberately does NOT call the legacy Docker stop utility because that
#   utility also stops Minikube. Environment Control scopes must remain
#   independent.
#
# Database and observability workloads are not individually destroyed.
#
set -Eeuo pipefail

echo
echo "=================================================="
echo " SHUTDOWN DOCKER ENVIRONMENT"
echo "=================================================="
echo

if ! command -v docker >/dev/null 2>&1; then
    echo "[ERROR] Docker CLI is not installed or not in PATH."
    exit 1
fi

if ! docker info >/dev/null 2>&1; then
    echo "[OK] Docker Desktop is already stopped or unavailable."
    exit 0
fi

if [[ "$(uname -s)" == Darwin ]] && ! command -v osascript >/dev/null 2>&1; then
    echo "[ERROR] osascript is required to stop Docker Desktop on macOS."
    exit 1
fi

# Quitting Docker also kills Minikube (it runs inside Docker). Stop it
# gracefully first -- databases paused in order, data retained.
if command -v minikube >/dev/null 2>&1 &&
   [[ "$(minikube status --format '{{.Host}}' 2>/dev/null || true)" == "Running" ]]; then
    echo "[INFO] Minikube is running -- shutting it down gracefully first"
    if ! bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/minikube/shutdown.sh"; then
        echo "[ERROR] Minikube did not shut down cleanly -- NOT quitting Docker Desktop."
        exit 1
    fi
fi

# Stop remaining containers gracefully (databases flush and keep their volumes).
RUNNING="$(docker ps -q)"
if [[ -n "${RUNNING}" ]]; then
    echo "[STOP] Stopping $(echo "${RUNNING}" | wc -l | tr -d ' ') container(s) gracefully (30s grace)..."
    docker stop -t 30 ${RUNNING} >/dev/null || echo "[WARN] Some containers did not stop cleanly."
fi

if [[ "$(uname -s)" != Darwin ]]; then
    # Linux: the Docker engine is a system service shared with other work --
    # the platform's containers are stopped above; the engine keeps running.
    echo "[OK] Containers stopped. On Linux the Docker engine is a system service and stays running."
    echo
    echo "=================================================="
    echo " DOCKER ENVIRONMENT SHUT DOWN"
    echo "=================================================="
    echo
    exit 0
fi

echo "[STOP] Quitting Docker Desktop..."
osascript -e 'quit app "Docker"'

echo "[INFO] Waiting for Docker daemon to stop..."

waited=0
timeout="${DOCKER_SHUTDOWN_TIMEOUT_S:-60}"

while docker info >/dev/null 2>&1; do
    sleep 2
    waited=$((waited + 2))

    if [[ "${waited}" -ge "${timeout}" ]]; then
        echo "[ERROR] Docker Desktop did not stop within ${timeout}s."
        exit 1
    fi
done

echo "[OK] Docker Desktop stopped."

echo
echo "=================================================="
echo " DOCKER ENVIRONMENT SHUT DOWN"
echo "=================================================="
echo
