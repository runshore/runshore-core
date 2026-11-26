#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"

echo
echo "=================================================="
echo " APPLY LOGICAL FAILURE"
echo "=================================================="

"$(dirname "$0")/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
logical_failure.sql

echo
echo "=================================================="
echo " FAILURE COMPLETE"
echo "=================================================="
