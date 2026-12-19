#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "${SCRIPT_DIR}/lib/common.sh"

################################################################################
# Usage
################################################################################

usage() {

cat <<USAGE

Database Platform Engineering Audit

Usage:

    audit.sh mysql
    audit.sh postgres
    audit.sh mongodb
    audit.sh sybase
    audit.sh all

USAGE

}

################################################################################

[[ $# -eq 1 ]] || {
    usage
    exit 1
}

TARGET="$1"

case "${TARGET}" in

    mysql|postgres|mongodb|sybase|all)
        ;;

    *)
        usage
        exit 1
        ;;

esac

ROOT="$(find_repo_root)"

TIMESTAMP="$(timestamp)"

REPORT_ROOT="${ROOT}/audit"

REPORT_DIR="${REPORT_ROOT}/${TARGET}_${TIMESTAMP}"

mkdir -p "${REPORT_DIR}"

export AUDIT_PLATFORM="${TARGET}"
export AUDIT_REPORT_DIR="${REPORT_DIR}"
export REPOSITORY_ROOT="${ROOT}"

banner "DATABASE PLATFORM AUDIT"

echo
echo "Repository : ${ROOT}"
echo "Platform   : ${TARGET}"
echo "Report     : ${REPORT_DIR}"

################################################################################
# Verify scripts
################################################################################

REQUIRED=(
collect_repository.sh
collect_kubernetes.sh
collect_runtime.sh
analyse.sh
recommend.sh
)

for script in "${REQUIRED[@]}"
do

    [[ -x "${SCRIPT_DIR}/${script}" ]] || {

        echo
        echo "[ERROR] Missing ${script}"
        exit 1

    }

done

################################################################################
# Execute
################################################################################

banner "Repository Collection"

"${SCRIPT_DIR}/collect_repository.sh"

banner "Kubernetes Collection"

"${SCRIPT_DIR}/collect_kubernetes.sh"

banner "Runtime Collection"

"${SCRIPT_DIR}/collect_runtime.sh"

banner "Analysis"

"${SCRIPT_DIR}/analyse.sh"

banner "Recommendations"

"${SCRIPT_DIR}/recommend.sh"

################################################################################

banner "Audit Complete"

echo
echo "Report Location"

echo
echo "    ${REPORT_DIR}"

echo

find "${REPORT_DIR}" -maxdepth 2 -type f | sort || true

