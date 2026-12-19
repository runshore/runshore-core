#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
. "${SCRIPT_DIR}/../lib/bootstrap.sh"
. "${SCRIPT_DIR}/../lib/logging.sh"
. "${SCRIPT_DIR}/../lib/filesystem.sh"
. "${SCRIPT_DIR}/../lib/validation.sh"
require_command bash
ensure_dir "${RUNTIME_ROOT}/test"
log_info "Shared library validation passed."
