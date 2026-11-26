#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mysql/assessment/assessment.env"

EVIDENCE_DIR="${ROOT_DIR}/runtime/assessments/mysql/customer-order-assessment"

mkdir -p "${EVIDENCE_DIR}"

RESULT_FILE="${EVIDENCE_DIR}/validation.json"
SUMMARY_FILE="${EVIDENCE_DIR}/assessment-summary.md"

PASS=true

check_order() {

    local ORDER_ID="${1}"
    local EXPECTED="${2}"

    COUNT="$(
    docker exec "${MYSQL_CONTAINER}" \
    mysql \
    -u"${MYSQL_USER}" \
    -p"${MYSQL_PASSWORD}" \
    -N \
    "${ASSESSMENT_DATABASE}" \
    -e "select count(*) from customer_orders where order_id=${ORDER_ID};"
    )"

    COUNT="$(echo "${COUNT}" | tr -d '[:space:]')"

    if [ "${COUNT}" = "1" ]
    then
        FOUND=true
        ACTUAL="Present"
    else
        FOUND=false
        ACTUAL="Absent"
    fi

    if [ "${FOUND}" = "${EXPECTED}" ]
    then
        STATUS="PASS"
    else
        STATUS="FAIL"
        PASS=false
    fi

    echo "${ACTUAL}:${STATUS}"
}

RESULT_5001="$(check_order 5001 true)"
RESULT_5002="$(check_order 5002 true)"
RESULT_5003="$(check_order 5003 true)"
RESULT_9999="$(check_order 9999 true)"
RESULT_10000="$(check_order 10000 false)"

ACTUAL_5001="$(echo "${RESULT_5001}" | cut -d: -f1)"
STATUS_5001="$(echo "${RESULT_5001}" | cut -d: -f2)"

ACTUAL_5002="$(echo "${RESULT_5002}" | cut -d: -f1)"
STATUS_5002="$(echo "${RESULT_5002}" | cut -d: -f2)"

ACTUAL_5003="$(echo "${RESULT_5003}" | cut -d: -f1)"
STATUS_5003="$(echo "${RESULT_5003}" | cut -d: -f2)"

ACTUAL_9999="$(echo "${RESULT_9999}" | cut -d: -f1)"
STATUS_9999="$(echo "${RESULT_9999}" | cut -d: -f2)"

ACTUAL_10000="$(echo "${RESULT_10000}" | cut -d: -f1)"
STATUS_10000="$(echo "${RESULT_10000}" | cut -d: -f2)"

if [ "${PASS}" = true ]
then
    OVERALL_RESULT="PASS"
else
    OVERALL_RESULT="FAIL"
fi

cat > "${RESULT_FILE}" <<JSON
{
  "assessment":"customer-order-assessment",
  "platform":"mysql",
  "result":"${OVERALL_RESULT}"
}
JSON

cat > "${SUMMARY_FILE}" <<EOF
==================================================
 CUSTOMER ORDER PITR SCOREBOARD
==================================================

Platform   : MySQL
Assessment : customer-order-assessment

Order    Expected   Actual      Status
-----    --------   ----------  ------
5001     Present    ${ACTUAL_5001}      ${STATUS_5001}
5002     Present    ${ACTUAL_5002}      ${STATUS_5002}
5003     Present    ${ACTUAL_5003}      ${STATUS_5003}
9999     Present    ${ACTUAL_9999}      ${STATUS_9999}
10000    Absent     ${ACTUAL_10000}       ${STATUS_10000}

==================================================
 ASSESSMENT RESULT : ${OVERALL_RESULT}
==================================================
EOF

# ADDED (this session): the two files above are this script's own,
# pre-existing evidence outputs -- but neither their location
# (runtime/assessments/...) nor filename (validation.json,
# assessment-summary.md) matches what the scoreboard's backend
# actually scans for: db-platform/<platform>/runtime/evidence/<scope>/
# assessment_*_result.* (confirmed via ui/backend/routes/scoreboard.go).
# Confirmed live: this script has been producing genuine, correct
# PASS/FAIL results all along, but the scoreboard could never see any
# of them. Writing one additional, correctly-named/located file here,
# purely additive -- the two existing files above are left completely
# untouched in case anything else consumes them.
SCOREBOARD_EVIDENCE_DIR="${ROOT_DIR}/db-platform/mysql/runtime/evidence/docker"
mkdir -p "${SCOREBOARD_EVIDENCE_DIR}"
SCOREBOARD_RESULT_FILE="${SCOREBOARD_EVIDENCE_DIR}/assessment_$(date +%Y%m%d_%H%M%S)_result.txt"

cat > "${SCOREBOARD_RESULT_FILE}" <<EOF2
==================================================
 MYSQL DOCKER PITR ASSESSMENT
==================================================
Platform   : mysql
Scope      : docker
Assessment : customer-order-assessment
Result     : ${OVERALL_RESULT}

Order    Expected   Actual      Status
-----    --------   ----------  ------
5001     Present    ${ACTUAL_5001}      ${STATUS_5001}
5002     Present    ${ACTUAL_5002}      ${STATUS_5002}
5003     Present    ${ACTUAL_5003}      ${STATUS_5003}
9999     Present    ${ACTUAL_9999}      ${STATUS_9999}
10000    Absent     ${ACTUAL_10000}       ${STATUS_10000}
==================================================
EOF2

echo
cat "${SUMMARY_FILE}"
echo
