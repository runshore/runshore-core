#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
#
# Platform Orchestration Next
#
# Shared Migration
#
################################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/../shared/bootstrap/load.sh"

log_info "Migrating shared framework..."

################################################################################
# Directories
################################################################################

mkdir -p shared/bootstrap
mkdir -p shared/lib
mkdir -p shared/logging
mkdir -p shared/runtime
mkdir -p shared/utils

################################################################################
# Platform Libraries
################################################################################

copy_if_exists() {

    local src="$1"
    local dst="$2"

    if [[ -f "${src}" ]]; then

        mkdir -p "$(dirname "${dst}")"

        cp -f "${src}" "${dst}"

        log_info "Copied ${src}"

    fi

}

################################################################################
# Migrate Platform Libraries
################################################################################

copy_if_exists platform/lib/discovery.sh \
               shared/lib/discovery.sh

copy_if_exists platform/lib/platform_runtime.sh \
               shared/runtime/platform_runtime.sh

copy_if_exists platform/lib/observability_runtime.sh \
               shared/runtime/observability_runtime.sh

copy_if_exists platform/lib/run_selected_platform.sh \
               shared/lib/run_selected_platform.sh

################################################################################
# Permissions
################################################################################

find shared -name "*.sh" -exec chmod +x {} \;

################################################################################

log_success "Shared migration complete."
