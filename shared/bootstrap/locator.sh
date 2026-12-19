#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
#
# Repository Locator
#
################################################################################

bootstrap_find_repo_root() {

    local start_dir="${1:-$PWD}"
    local dir

    dir="$(cd "${start_dir}" && pwd)"

    while [[ "${dir}" != "/" ]]; do

        if [[ -d "${dir}/.git" ]] &&
           [[ -d "${dir}/db" ]] &&
           [[ -d "${dir}/platform" ]] &&
           [[ -d "${dir}/shared" ]]; then

            printf '%s\n' "${dir}"
            return 0

        fi

        dir="$(dirname "${dir}")"

    done

    echo "ERROR: Unable to locate Platform Orchestration repository." >&2
    exit 1

}
