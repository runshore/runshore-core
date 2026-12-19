#!/usr/bin/env bash
# General shared shell helpers.
#
# This library intentionally enables errexit and pipefail when sourced, as the
# original implementation did. Callers should account for that shell contract.

set -eo pipefail

# Load a caller-selected environment file. Sourcing is intentional: values
# must remain available in the calling shell.
load_env() {
    local env_file="${1:-}"

    if [[ -z "${env_file}" ]]; then
        echo "[ERROR] load_env requires env file path"
        return 1
    fi

    if [[ ! -f "${env_file}" ]]; then
        echo "[ERROR] Missing env file: ${env_file}"
        return 1
    fi

    # shellcheck disable=SC1090
    source "${env_file}"
}

# Emit consistent informational and error messages.
log() {
    echo "[INFO] $*"
}

error() {
    echo "[ERROR] $*" >&2
}

# Resolve the directory of the script that called get_script_dir.
get_script_dir() {
    cd "$(dirname "${BASH_SOURCE[1]}")" && pwd
}

# Resolve the repository root relative to the calling script's directory.
get_repo_root() {
    local script_dir
    script_dir="$(get_script_dir)"
    cd "${script_dir}/../.." && pwd
}
