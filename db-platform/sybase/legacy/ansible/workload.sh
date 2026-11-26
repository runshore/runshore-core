#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"

echo
echo "=================================================="
echo " APPLY WORKLOAD"
echo "=================================================="

"$(dirname "$0")/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
oltp_workload.sql

echo
echo "=================================================="
echo " WORKLOAD COMPLETE"
echo "=================================================="
