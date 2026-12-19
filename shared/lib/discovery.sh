#!/usr/bin/env bash
# Shared repository discovery helpers.
#
# Sourcing this file enables strict shell options, matching the original
# library contract. The repository root is derived from this file's location,
# not the caller's current working directory.

set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# Print database platform directory names, excluding the shared `common`
# implementation directory. Output is sorted for stable UI and test results.
discover_platforms() {
    find "${ROOT_DIR}/db-platform" \
        -mindepth 1 \
        -maxdepth 1 \
        -type d \
        ! -name common \
        -exec basename {} \; \
        | sort
}

# Print assessment directory names from the shared assessment catalogue.
discover_assessments() {
    find "${ROOT_DIR}/db-platform/common/assessments" \
        -mindepth 1 \
        -maxdepth 1 \
        -type d \
        -exec basename {} \; \
        | sort
}

# Print observability integration directory names.
discover_observability() {
    find "${ROOT_DIR}/observability" \
        -mindepth 1 \
        -maxdepth 1 \
        -type d \
        -exec basename {} \; \
        | sort
}
