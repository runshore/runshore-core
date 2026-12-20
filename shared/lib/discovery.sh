#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd
)"

discover_platforms() {

    find "${ROOT_DIR}/db-platform" \
        -mindepth 1 \
        -maxdepth 1 \
        -type d \
        ! -name common \
        -exec basename {} \; \
        | sort
}

discover_assessments() {

    find "${ROOT_DIR}/db-platform/common/assessments" \
        -mindepth 1 \
        -maxdepth 1 \
        -type d \
        -exec basename {} \; \
        | sort
}

discover_observability() {

    find "${ROOT_DIR}/observability" \
        -mindepth 1 \
        -maxdepth 1 \
        -type d \
        -exec basename {} \; \
        | sort
}
