#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mongodb/shared/env/mongodb.env"

ASSESSMENT_DIR="${1:?assessment path required}"
ASSESSMENT_DB="${ASSESSMENT_DB:-customer_order_assessment}"
COLLECTION="${COLLECTION:-orders}"

###############################################################################
# ORDER STATE
###############################################################################

order_exists()
{
    local order_id="$1"

    docker exec "${MONGODB_CONTAINER}" \
        mongosh \
        -u "${MONGODB_USER}" \
        -p "${MONGODB_PASSWORD}" \
        --authenticationDatabase "${MONGODB_AUTH_DB}" \
        --quiet \
        --eval "
            const assessment =
                db.getSiblingDB('${ASSESSMENT_DB}');

            print(
                assessment.${COLLECTION}.countDocuments({
                    order_id: ${order_id}
                }) > 0 ? 'Present' : 'Absent'
            );
        " |
        tail -1 |
        tr -d '\r'
}

###############################################################################
# SCOREBOARD
###############################################################################

# Computation split from display, same fix as
# db-platform/sybase/assessment/docker/run_assessment.sh: validate_order
# used to print each row as it validated, forcing the scoreboard table
# to always appear before the ASSESSMENT RESULT banner below it. Now it
# only computes and stores each row; print_scoreboard renders them on
# demand, called after the RESULT banner instead of before it.
FAILED=0
SCOREBOARD_ROWS=()

validate_order()
{
    local order_id="$1"
    local expected="$2"
    local actual
    local status

    actual="$(order_exists "${order_id}")"

    if [[ "${actual}" == "${expected}" ]]
    then
        status="PASS"
    else
        status="FAIL"
        FAILED=$((FAILED + 1))
    fi

    SCOREBOARD_ROWS+=("$(printf "%-8s %-10s %-11s %s" "${order_id}" "${expected}" "${actual}" "${status}")")
}

validate_order 5001 Present
validate_order 5002 Present
validate_order 5003 Present
validate_order 9999 Present
validate_order 10000 Absent

print_scoreboard()
{
    echo
    echo "=================================================="
    echo " CUSTOMER ORDER PITR SCOREBOARD"
    echo "=================================================="
    echo

    echo "Platform   : MongoDB"
    echo "Assessment : customer-order-assessment"
    echo

    printf "%-8s %-10s %-11s %s\n" \
        "Order" \
        "Expected" \
        "Actual" \
        "Status"

    printf "%-8s %-10s %-11s %s\n" \
        "-----" \
        "--------" \
        "----------" \
        "------"

    local row
    for row in "${SCOREBOARD_ROWS[@]}"; do
        echo "${row}"
    done

    echo
    echo "=================================================="
    echo
}

###############################################################################
# RESULT
###############################################################################

write_scoreboard_evidence()
{
    local overall_result="$1"

    local evidence_dir="${ROOT_DIR}/db-platform/mongodb/runtime/evidence/docker"
    mkdir -p "${evidence_dir}"

    local result_file="${evidence_dir}/assessment_$(date +%Y%m%d_%H%M%S)_result.txt"

    {
        echo "=================================================="
        echo " MONGODB DOCKER PITR ASSESSMENT"
        echo "=================================================="
        echo "Platform   : mongodb"
        echo "Scope      : docker"
        echo "Assessment : customer-order-assessment"
        echo "Result     : ${overall_result}"
        echo
        printf "%-8s %-10s %-11s %s\n" "Order" "Expected" "Actual" "Status"
        printf "%-8s %-10s %-11s %s\n" "-----" "--------" "----------" "------"
        local row
        for row in "${SCOREBOARD_ROWS[@]}"; do
            echo "${row}"
        done
        echo "=================================================="
    } > "${result_file}"
}

if [[ "${FAILED}" -eq 0 ]]
then
    echo "==================================================" 
    echo " ASSESSMENT RESULT : PASS"
    echo "=================================================="
    echo

    print_scoreboard

    write_scoreboard_evidence "PASS"

    exit 0
fi

echo "=================================================="
echo " ASSESSMENT RESULT : FAIL"
echo "=================================================="
echo

print_scoreboard

write_scoreboard_evidence "FAIL"

exit 1
