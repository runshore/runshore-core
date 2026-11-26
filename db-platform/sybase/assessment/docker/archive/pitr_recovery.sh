#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

INTERACTIVE=false

if [ "${1:-}" = "-i" ]; then
    INTERACTIVE=true
    shift
fi

ASSESSMENT_DIR="${1:?assessment path required}"

echo
echo "=================================================="
echo " SYBASE PITR ASSESSMENT"
echo "=================================================="

###############################################################################
# WORKLOAD
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/workload.sh" \
"${ASSESSMENT_DIR}"

"${ROOT_DIR}/db-platform/sybase/assessment/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
evidence.sql \
02_workload.txt

###############################################################################
# TLOG 1
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/tlog_backup.sh" tlog1

###############################################################################
# PITR MARKER
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/pitr.sh" \
"${ASSESSMENT_DIR}"

"${ROOT_DIR}/db-platform/sybase/assessment/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
evidence.sql \
03_marker.txt

"${ROOT_DIR}/db-platform/sybase/assessment/review_gate.sh" \
"${INTERACTIVE}" \
"MARKER EVIDENCE GENERATED"

###############################################################################
# TLOG 2
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/tlog_backup.sh" tlog2

###############################################################################
# POST PITR ACTIVITY
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
post_pitr.sql \
04_post_pitr.txt

"${ROOT_DIR}/db-platform/sybase/assessment/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
evidence.sql \
04_post_pitr.txt

"${ROOT_DIR}/db-platform/sybase/assessment/review_gate.sh" \
"${INTERACTIVE}" \
"POST PITR EVIDENCE GENERATED"

###############################################################################
# TLOG 3
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/tlog_backup.sh" tlog3

###############################################################################
# FAILURE
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/failure.sh" \
"${ASSESSMENT_DIR}"

"${ROOT_DIR}/db-platform/sybase/assessment/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
evidence.sql \
05_failure.txt

"${ROOT_DIR}/db-platform/sybase/assessment/review_gate.sh" \
"${INTERACTIVE}" \
"FAILURE EVIDENCE GENERATED"

###############################################################################
# RESTORE
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/restore.sh"

###############################################################################
# LOAD REQUIRED LOGS
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/load_tlogs.sh"

###############################################################################
# RECOVERY COMPLETION
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/online_database.sh"

"${ROOT_DIR}/db-platform/sybase/assessment/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
evidence.sql \
06_recovery.txt

"${ROOT_DIR}/db-platform/sybase/assessment/review_gate.sh" \
"${INTERACTIVE}" \
"RECOVERY EVIDENCE GENERATED"

###############################################################################
# VALIDATION
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
validation.sql \
07_validation.txt

echo
echo "=================================================="
echo " PITR COMPLETE"
echo "=================================================="
