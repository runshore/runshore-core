#!/usr/bin/env bash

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

for f in \
01_baseline.txt \
02_workload.txt \
03_marker.txt \
04_post_pitr.txt \
05_failure.txt \
06_recovery.txt \
07_validation.txt
do
    touch "${EVIDENCE_DIR}/${f}"
done

rm -f "${EVIDENCE_DIR}/validation.json"
rm -f "${EVIDENCE_DIR}/assessment-summary.md"

echo
echo "=================================================="
echo " ASSESSMENT EVIDENCE INITIALIZED"
echo "=================================================="
echo "Database : ${ASSESSMENT_DATABASE}"
echo "Evidence : ${EVIDENCE_DIR}"
echo

ls -1 "${EVIDENCE_DIR}"

echo
echo "Expected Generated Artifacts:"
echo "  validation.json"
echo "  assessment-summary.md"
echo
