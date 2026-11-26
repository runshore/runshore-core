#!/usr/bin/env bash
#
# Deploy the local Docker environment.
#
# Environment responsibility only:
#   - start Docker Desktop
#
# Database and observability workloads are managed separately.
#
set -Eeuo pipefail

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" &&
    pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../.." &&
    pwd
)"

START_SCRIPT="${ROOT_DIR}/platform/local/docker/start.sh"

echo
echo "=================================================="
echo " DEPLOY DOCKER ENVIRONMENT"
echo "=================================================="
echo

if [[ ! -f "${START_SCRIPT}" ]]; then
    echo "[ERROR] Docker start utility not found:"
    echo "        ${START_SCRIPT}"
    exit 1
fi

if [[ ! -x "${START_SCRIPT}" ]]; then
    echo "[ERROR] Docker start utility is not executable:"
    echo "        ${START_SCRIPT}"
    exit 1
fi

echo "[INFO] Starting Docker (Docker Desktop on macOS, the Docker engine on Linux)"

"${START_SCRIPT}"

echo
echo "=================================================="
echo " DOCKER ENVIRONMENT READY"
echo "=================================================="
echo
