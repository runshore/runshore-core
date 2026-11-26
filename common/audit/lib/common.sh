#!/usr/bin/env bash

set -Eeuo pipefail

timestamp() {

    date '+%Y%m%d_%H%M%S'

}

banner() {

    echo
    echo "============================================================"
    echo " $*"
    echo "============================================================"

}

die() {

    echo
    echo "[ERROR] $*" >&2
    exit 1

}

require_command() {

    command -v "$1" >/dev/null 2>&1 || die "Missing command: $1"

}

find_repo_root() {

    local dir="$PWD"

    while [[ "$dir" != "/" ]]; do

        if [[ -d "$dir/db-platform" ]] && [[ -d "$dir/shared" ]]; then
            echo "$dir"
            return
        fi

        dir="$(dirname "$dir")"

    done

    die "Repository root not found."

}
