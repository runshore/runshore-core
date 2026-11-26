#!/usr/bin/env bash

# RunShore standalone PostgreSQL PMM unregistration utility.
#
# Purpose:
#   Invoke the established Kubernetes/CNPG PostgreSQL unregister workflow.
#
# Design:
#   - Preserve the original repository implementation.
#   - Do not duplicate or modify the underlying unregister logic.
#   - Resolve the repository root independently of the working directory.
#   - Return the original script's exit status.

set -Eeuo pipefail

# Resolve this script's location and the repository root.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Identify the existing, tested PostgreSQL unregister implementation.
UNREGISTER_SCRIPT="${ROOT_DIR}/observability/pmm/registration/kubernetes/postgres/unregister.sh"

# Stop if the original implementation is unavailable.
if [[ ! -f "${UNREGISTER_SCRIPT}" ]]; then
    echo "[ERROR] PostgreSQL PMM unregister script not found:"
    echo "${UNREGISTER_SCRIPT}"
    exit 1
fi

# Delegate execution to the established implementation.
exec bash "${UNREGISTER_SCRIPT}" "$@"
