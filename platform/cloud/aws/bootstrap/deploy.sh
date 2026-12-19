#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

DEPLOY_SCRIPT="${SCRIPT_DIR}/deploy_infrastructure.sh"

[[ -f "${DEPLOY_SCRIPT}" ]] || {
    echo "[ERROR] AWS deployment implementation missing: ${DEPLOY_SCRIPT}"
    exit 1
}

exec bash "${DEPLOY_SCRIPT}" "$@"
