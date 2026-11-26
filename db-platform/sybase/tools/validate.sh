#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd
)"

bash "${ROOT_DIR}/db-platform/sybase/validation/validate_ase.sh"
