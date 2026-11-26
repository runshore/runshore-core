#!/usr/bin/env bash
###############################################################################
# platform/local/docker/restart.sh
#
# Repair a hung/unhealthy Docker Desktop engine from the UI.
#
# Healthy = a timed "docker ps" answers without error. (docker info can look
# fine while the engine returns "500 Internal Server Error" -- seen live.)
#
#   healthy   -> report and do nothing (unless RESTART_FORCE=1)
#   unhealthy -> full restart: quit Docker Desktop, stop its background
#                services, reopen, wait until docker ps answers
#   then      -> if a minikube profile exists, run minikube/deploy.sh
#                (starts minikube, reconciles addons, resumes paused databases)
#
# Final line: STATUS: OK | RESTARTED | ERROR
###############################################################################

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MINIKUBE_DEPLOY="${SCRIPT_DIR}/../minikube/deploy.sh"
PROFILE="${MINIKUBE_PROFILE:-minikube}"
WAIT_SECONDS="${DOCKER_RESTART_WAIT:-240}"
FORCE="${RESTART_FORCE:-0}"
START_MINIKUBE="${RESTART_START_MINIKUBE:-1}"

fail() { echo "[ERROR] $*"; echo "STATUS: ERROR"; exit 1; }

# Run a command with a timeout (macOS has no 'timeout').
with_timeout() { local secs="$1"; shift; perl -e 'alarm shift; exec @ARGV' "${secs}" "$@"; }

docker_healthy() {
    local out
    out="$(with_timeout 15 docker ps -q 2>&1)" || return 1
    if echo "${out}" | grep -qiE 'Internal Server Error|Cannot connect|error during connect'; then
        return 1
    fi
    return 0
}

echo "=================================================="
echo " DOCKER ENGINE RESTART"
echo "=================================================="

command -v docker >/dev/null 2>&1 || fail "Docker CLI not found."
# macOS: restarts Docker Desktop. Linux: restarts the Docker engine service.

RESTARTED=0

if docker_healthy && [[ "${FORCE}" != "1" ]]; then
    echo "[OK] Docker engine is healthy -- no restart needed."
else
    if [[ "${FORCE}" == "1" ]]; then
        echo "[INFO] Forced restart requested."
    else
        echo "[WARN] Docker engine is NOT healthy (hung or returning errors)."
    fi

    if [[ "$(uname -s)" == Darwin ]]; then
        echo "[STOP] Quitting Docker Desktop..."
        osascript -e 'quit app "Docker"' >/dev/null 2>&1 || true
        sleep 5

        echo "[STOP] Stopping leftover Docker background services..."
        pkill -f 'com.docker.backend|com.docker.virtualization|Docker Desktop' 2>/dev/null || true
        sleep 5

        echo "[START] Opening Docker Desktop..."
        open -a Docker || fail "Could not open Docker Desktop."
    else
        # shellcheck source=../../lib/docker_engine.sh
        source "${SCRIPT_DIR}/../../lib/docker_engine.sh"
        echo "[RESTART] Restarting the Docker engine (Linux)..."
        docker_engine_restart_linux || fail "Could not restart the Docker engine -- run: sudo systemctl restart docker"
    fi

    echo "[INFO] Waiting up to ${WAIT_SECONDS}s for the engine to answer..."
    elapsed=0
    until docker_healthy; do
        if [[ "${elapsed}" -ge "${WAIT_SECONDS}" ]]; then
            fail "Docker engine did not become healthy within ${WAIT_SECONDS}s. Check the Docker Desktop window (it usually shows the reason)."
        fi
        sleep 10
        elapsed=$((elapsed + 10))
        echo "       ${elapsed}s -- still starting"
    done
    echo "[OK] Docker engine healthy: $(with_timeout 15 docker version --format '{{.Server.Version}}' 2>/dev/null || echo unknown)"
    RESTARTED=1
fi

# Bring minikube (and paused databases) back if a profile exists.
if [[ "${START_MINIKUBE}" == "1" ]] && command -v minikube >/dev/null 2>&1; then
    if with_timeout 60 minikube profile list -o json 2>/dev/null | grep -q "\"Name\":\"${PROFILE}\""; then
        echo
        echo "[INFO] Minikube profile '${PROFILE}' found -- ensuring it is running"
        if [[ -x "${MINIKUBE_DEPLOY}" ]] || [[ -f "${MINIKUBE_DEPLOY}" ]]; then
            SKIP_DOCKER_CHECK=1 bash "${MINIKUBE_DEPLOY}" || fail "Minikube did not start cleanly (see output above)."
            echo "[OK] Minikube running"
            echo "[INFO] If MySQL reports a full cluster crash, use RECOVER (Kubernetes scope)."
        else
            echo "[WARN] ${MINIKUBE_DEPLOY} not found -- start minikube from the Kubernetes scope DEPLOY."
        fi
    else
        echo "[INFO] No minikube profile '${PROFILE}' -- nothing more to start."
    fi
fi

echo
if [[ "${RESTARTED}" == "1" ]]; then
    echo "STATUS: RESTARTED"
else
    echo "STATUS: OK"
fi
