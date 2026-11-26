#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${SCRIPT_DIR}/docker/load_selected_database.sh"

echo
echo "=================================================="
echo " APPLY PITR MARKER"
echo "=================================================="
echo

"${SCRIPT_DIR}/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
pitr_marker.sql

sleep 2

PITR_TIMESTAMP="$(date '+%Y-%m-%d %H:%M:%S')"

mkdir -p "${ASSESSMENT_RUNTIME_DIR}"

cat > "${ASSESSMENT_RUNTIME_DIR}/pitr.env" <<EOT
export PITR_DATABASE="${ASSESSMENT_DATABASE}"
export PITR_TIMESTAMP="${PITR_TIMESTAMP}"
export PITR_MARKER_ORDER_ID="9999"
export PITR_STOP_LOG="tlog2"
EOT

echo
echo "=================================================="
echo " PITR RECOVERY TARGET"
echo "=================================================="
echo "Database  : ${ASSESSMENT_DATABASE}"
echo "Marker    : 9999"
echo "Stop Log  : tlog2"
echo "Timestamp : ${PITR_TIMESTAMP}"
echo

echo
echo "=================================================="
echo " PITR MARKER COMPLETE"
echo "=================================================="
echo

