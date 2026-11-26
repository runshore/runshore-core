#!/usr/bin/env bash
set -eo pipefail
###############################################################################
# LOAD ENVIRONMENT
###############################################################################
load_env() {
    local SCRIPT_DIR
    local BASE_DIR
    local PLATFORM_ENV_FILE
    local ENV_FILE
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    BASE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
    # Self-located, not hardcoded — BASE_DIR above already computes the
    # correct repo path (confirmed by its own debug echo), it was just
    # never used. ROOT_DIR now walks up from BASE_DIR
    # (observability/newrelic) two more levels to the real repo root,
    # instead of the stale ${HOME}/platform-orchestration-next (missing -next).
    ROOT_DIR="$(cd "${BASE_DIR}/../.." && pwd)"
    echo "BASE_DIR -> $BASE_DIR"
    # platform.env must be sourced BEFORE newrelic.env — newrelic.env's
    # own RESOURCE_ROOT line references ${OBSERVABILITY_ROOT}, which is
    # only ever set inside platform.env. Sourcing newrelic.env alone
    # (the previous behavior) left that variable genuinely unset.
    PLATFORM_ENV_FILE="${ROOT_DIR}/shared/env/platform.env"
    if [[ ! -f "${PLATFORM_ENV_FILE}" ]]; then
        echo "[ERROR] Missing env file: ${PLATFORM_ENV_FILE}"
        exit 1
    fi
    source "${PLATFORM_ENV_FILE}"
    ENV_FILE="${ROOT_DIR}/shared/env/newrelic.env"
    if [[ ! -f "${ENV_FILE}" ]]; then
        echo "[ERROR] Missing env file: ${ENV_FILE}"
        exit 1
    fi
    source "${ENV_FILE}"
}
###############################################################################
# LOGGING
###############################################################################
log() {
    echo "[INFO] $1"
}
