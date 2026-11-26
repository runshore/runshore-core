#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

echo
echo "=================================================="
echo " APPLY LOGICAL FAILURE"
echo "=================================================="
echo

"${SCRIPT_DIR}/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
logical_failure.sql

echo
echo "=================================================="
echo " FAILURE COMPLETE"
echo "=================================================="
echo

