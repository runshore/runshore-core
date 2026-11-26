#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

echo
echo "=================================================="
echo " APPLY WORKLOAD"
echo "=================================================="
echo

"${SCRIPT_DIR}/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
oltp_workload.sql

echo
echo "=================================================="
echo " WORKLOAD COMPLETE"
echo "=================================================="
echo

