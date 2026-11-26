#!/usr/bin/env bash

set -eo pipefail

###############################################################################
# LOAD ENVIRONMENT
###############################################################################

load_env() {

    local ENV_FILE="${1:-}"

    if [[ -z "${ENV_FILE}" ]]; then
        echo "[ERROR] load_env requires env file path"
        return 1
    fi

    if [[ ! -f "${ENV_FILE}" ]]; then
        echo "[ERROR] Missing env file: ${ENV_FILE}"
        return 1
    fi

    source "${ENV_FILE}"
}

###############################################################################
# LOGGING
###############################################################################

log() {
    echo "[INFO] $*"
}

error() {
    echo "[ERROR] $*" >&2
}

###############################################################################
# REPOSITORY HELPERS
###############################################################################

get_script_dir() {
    cd "$(dirname "${BASH_SOURCE[1]}")" && pwd
}

get_repo_root() {

    local SCRIPT_DIR

    SCRIPT_DIR="$(get_script_dir)"

    cd "${SCRIPT_DIR}/../.." && pwd
}
