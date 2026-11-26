#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
#
# Universal Bootstrap Loader
#
# This file is intended to be copied verbatim into every executable script.
#
################################################################################

bootstrap_load() {

    local dir

    dir="$(cd "$(dirname "${BASH_SOURCE[1]}")" && pwd)"

    while [[ "${dir}" != "/" ]]; do

        if [[ -f "${dir}/shared/bootstrap/bootstrap.sh" ]]; then

            # shellcheck source=/dev/null
            source "${dir}/shared/bootstrap/bootstrap.sh"

            return 0

        fi

        dir="$(dirname "${dir}")"

    done

    echo "ERROR: Unable to locate shared/bootstrap/bootstrap.sh" >&2
    exit 1

}

bootstrap_load
