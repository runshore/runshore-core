set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${SCRIPT_DIR}/load_selected_database.sh"

EVIDENCE_DIR="${ASSESSMENT_RUNTIME_DIR}/evidence"

mkdir -p "${EVIDENCE_DIR}"

touch "${EVIDENCE_DIR}/01_baseline.txt"
touch "${EVIDENCE_DIR}/02_workload.txt"
touch "${EVIDENCE_DIR}/03_marker.txt"
touch "${EVIDENCE_DIR}/04_post_pitr.txt"
touch "${EVIDENCE_DIR}/05_failure.txt"
touch "${EVIDENCE_DIR}/06_recovery.txt"
touch "${EVIDENCE_DIR}/07_validation.txt"

cat > "${EVIDENCE_DIR}/summary.txt" <<SUMMARY
Assessment : ${ASSESSMENT_NAME}
Database   : ${ASSESSMENT_DATABASE}

Evidence Files

01_baseline.txt
02_workload.txt
03_marker.txt
04_post_pitr.txt
05_failure.txt
06_recovery.txt
07_validation.txt
SUMMARY

echo
echo "=================================================="
echo " ASSESSMENT EVIDENCE INITIALIZED"
echo "=================================================="
echo "Database : ${ASSESSMENT_DATABASE}"
echo "Evidence : ${EVIDENCE_DIR}"
echo

ls -1 "${EVIDENCE_DIR}"

