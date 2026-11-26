#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

echo
echo "=================================================="
echo " RESEED"
echo "=================================================="
echo

bash "${ROOT_DIR}/db-platform/mysql/assessment/schema.sh" \
"${ASSESSMENT_DIR}"

bash "${ROOT_DIR}/db-platform/mysql/assessment/seed.sh" \
"${ASSESSMENT_DIR}"

echo
echo "=================================================="
echo " RESEED COMPLETE"
echo "=================================================="
echo
