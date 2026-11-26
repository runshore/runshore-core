#!/usr/bin/env bash -x

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

ASSESSMENT_DIR="${ROOT_DIR}/db-platform/common/assessments/customer-order-assessment"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/load_selected_database.sh"

echo
echo "=================================================="
echo " DATABASE ASSESSMENT"
echo "=================================================="
echo "Assessment : ${ASSESSMENT_NAME}"
echo "Database   : ${ASSESSMENT_DATABASE}"
echo

###############################################################################
# PREPARE
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/prepare_assessment.sh"

###############################################################################
# SCHEMA
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/schema.sh" \
"${ASSESSMENT_DIR}"

###############################################################################
# SEED
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/seed.sh" \
"${ASSESSMENT_DIR}"

###############################################################################
# EVIDENCE
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/evidence.sh"

###############################################################################
# FULL BACKUP
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/backup.sh"

###############################################################################
# PITR RECOVERY ASSESSMENT
###############################################################################

"${ROOT_DIR}/db-platform/sybase/assessment/pitr_recovery.sh" \
"${ASSESSMENT_DIR}"

echo
echo "=================================================="
echo " ASSESSMENT COMPLETE"
echo "=================================================="
echo

