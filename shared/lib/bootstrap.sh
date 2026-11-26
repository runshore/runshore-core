#!/usr/bin/env bash
set -Eeuo pipefail
BOOTSTRAP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export DB_PLATFORM_ROOT="$(cd "${BOOTSTRAP_DIR}/../.." && pwd)"
export SHARED_ROOT="${DB_PLATFORM_ROOT}/shared"
export RUNTIME_ROOT="${DB_PLATFORM_ROOT}/runtime"
export LOG_ROOT="${DB_PLATFORM_ROOT}/logs"
mkdir -p "${LOG_ROOT}" "${RUNTIME_ROOT}"
