#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../.." && pwd
)"

ASSESSMENT_DIR="${ROOT_DIR}/db-platform/common/assessments/customer-order-assessment"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${SCRIPT_DIR}/load_selected_database.sh"

echo
echo "=================================================="
echo " DATABASE ASSESSMENT"
echo "=================================================="
echo "Assessment : ${ASSESSMENT_NAME}"
echo "Database   : ${ASSESSMENT_DATABASE}"
echo

###############################################################################
# RESET ENVIRONMENT
###############################################################################

echo
echo "=================================================="
echo " RESET ENVIRONMENT"
echo "=================================================="
echo

"${SCRIPT_DIR}/reset_environment.sh"

###############################################################################
# PREPARE
###############################################################################

"${SCRIPT_DIR}/prepare_assessment.sh"

###############################################################################
# SCHEMA
###############################################################################

"${SCRIPT_DIR}/schema.sh" \
"${ASSESSMENT_DIR}"

###############################################################################
# SEED
###############################################################################

"${SCRIPT_DIR}/seed.sh" \
"${ASSESSMENT_DIR}"

###############################################################################
# EVIDENCE
###############################################################################

"${SCRIPT_DIR}/evidence.sh"

###############################################################################
# FULL BACKUP
###############################################################################

"${SCRIPT_DIR}/backup.sh"

###############################################################################
# PITR RECOVERY
###############################################################################

"${SCRIPT_DIR}/pitr_recovery.sh" \
"${ASSESSMENT_DIR}"

###############################################################################
# ASSESSMENT NARRATIVE
###############################################################################

echo
echo "=================================================="
echo " ASSESSMENT NARRATIVE"
echo "=================================================="
echo

echo "Three baseline customer orders were created."
echo
echo "A full backup was taken."
echo
echo "A PITR marker (9999) was inserted."
echo
echo "Transaction log recovery positions were captured."
echo
echo "Additional activity (10000) occurred after the"
echo "desired recovery point."
echo
echo "Logical corruption was introduced."
echo
echo "The database was restored from backup."
echo
echo "Transaction logs were replayed to the PITR marker."
echo
echo "Recovery validation was performed."
echo

###############################################################################
# SCOREBOARD
###############################################################################

"${SCRIPT_DIR}/validation.sh"

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " SYBASE PITR ASSESSMENT COMPLETE"
echo "=================================================="
echo
