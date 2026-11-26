#!/usr/bin/env bash
# platform/local/docker/start.sh
#
# Starts Docker Desktop independently of the rest of the stack, and
# waits until it's genuinely ready (not just launched) before
# returning. Same wait-loop pattern already proven in
# manage-stack.sh's ensure_docker_running -- duplicated here
# deliberately so this script has zero dependency on the rest of the
# repo and can be run completely standalone.
#
# Does NOT automatically start minikube back up afterward -- that's a
# separate decision (each script
# owns exactly one backend). Run `minikube start` yourself afterward,
# or use manage-stack.sh's own check_cluster_backends if you want the
# full local-scope stack back.

set -euo pipefail

DOCKER_WAIT_TIMEOUT_S="${DOCKER_WAIT_TIMEOUT_S:-90}"

echo "=== Starting Docker Desktop ==="
echo

if docker info >/dev/null 2>&1; then
    echo "[OK] Docker Desktop already running"
    exit 0
fi

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lib/docker_engine.sh"
echo "[START] Starting $(docker_engine_name)..."
docker_engine_start || { echo "[ERROR] Could not start $(docker_engine_name)."; exit 1; }

waited=0
while ! docker info >/dev/null 2>&1; do
    sleep 2
    waited=$((waited + 2))
    if [[ "${waited}" -ge "${DOCKER_WAIT_TIMEOUT_S}" ]]; then
        echo "[ERROR] Docker Desktop did not become ready within ${DOCKER_WAIT_TIMEOUT_S}s."
        echo "        Check it manually (menu bar whale icon), then retry."
        exit 1
    fi
done

echo "[OK] Docker Desktop is ready (took ${waited}s)"
