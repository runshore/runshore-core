#!/usr/bin/env bash
#
# Validate the local Docker environment.
#
# Read-only:
#   - verifies Docker CLI exists
#   - verifies Docker daemon is reachable
#   - reports Docker server information
#
# Does not start Docker Desktop and does not modify workloads.
#
set -Eeuo pipefail
# dbplat: not-deployed guard
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/platform/lib/cluster_deployed_guard.sh"
skip_validate_if_not_deployed docker

echo
echo "=================================================="
echo " VALIDATE DOCKER ENVIRONMENT"
echo "=================================================="
echo

if ! command -v docker >/dev/null 2>&1; then
    echo "[FAIL] Docker CLI is not installed or not in PATH."
    exit 1
fi

echo "[OK] Docker CLI: $(command -v docker)"

if ! docker info >/dev/null 2>&1; then
    echo "[FAIL] Docker daemon is not reachable."
    echo "[FAIL] Docker Desktop may be stopped or not ready."
    exit 1
fi

echo "[OK] Docker daemon is reachable."

SERVER_VERSION="$(
    docker version \
        --format '{{.Server.Version}}' \
        2>/dev/null || true
)"

if [[ -n "${SERVER_VERSION}" ]]; then
    echo "[OK] Docker server version: ${SERVER_VERSION}"
fi

echo
echo "=================================================="
echo " DOCKER ENVIRONMENT VALIDATION: PASS"
echo "=================================================="
echo
