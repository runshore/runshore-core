#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cd "${ROOT_DIR}"

# Each entry: directory relative to ROOT_DIR, and the validate.sh path
# relative to that directory. Kept explicit per-entry rather than assuming
# one fixed suffix, since database platforms use deploy/kubernetes/ (or
# deploy/vm/ for sybase) while platform/cloud/aws still uses the older bootstrap/
# layout that was never part of the restructuring.
PLATFORMS=(
    "platform/cloud/aws:bootstrap/validate.sh"
    "db-platform/mongodb:deploy/kubernetes/validate.sh"
    "db-platform/mysql:deploy/kubernetes/validate.sh"
    "db-platform/postgres:deploy/kubernetes/validate.sh"
    "db-platform/sybase:deploy/vm/validate.sh"
    "observability/newrelic:deploy/kubernetes/validate.sh"
    "observability/pmm:deploy/kubernetes/validate.sh"
    "observability/splunk:deploy/kubernetes/validate.sh"
)

FAILED=0

echo
echo "=================================================="
echo " VALIDATE PLATFORM LIFECYCLE"
echo "=================================================="

for entry in "${PLATFORMS[@]}"
do
    platform="${entry%%:*}"
    suffix="${entry#*:}"
    VALIDATE_SCRIPT="${ROOT_DIR}/${platform}/${suffix}"

    echo
    echo "[PLATFORM] ${platform}"

    if [[ ! -f "${VALIDATE_SCRIPT}" ]]
    then
        echo "[ERROR] Validation entrypoint missing: ${VALIDATE_SCRIPT}"
        FAILED=1
        continue
    fi

    if ! bash -n "${VALIDATE_SCRIPT}"
    then
        echo "[ERROR] Validation entrypoint malformed"
        FAILED=1
        continue
    fi

    if bash "${VALIDATE_SCRIPT}"
    then
        echo "[OK] ${platform}"
    else
        echo "[ERROR] ${platform}"
        FAILED=1
    fi
done

echo

if [[ "${FAILED}" -ne 0 ]]
then
    echo "=================================================="
    echo " PLATFORM VALIDATION FAILED"
    echo "=================================================="
    exit 1
fi

echo "=================================================="
echo " PLATFORM VALIDATION PASSED"
echo "=================================================="
