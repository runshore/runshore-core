#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/db-platform/sybase/shared/env/sybase.env"
#source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"

SELECTED_DATABASE_FILE="${ASSESSMENT_RUNTIME_DIR}/selected_database"

if [ ! -f "${SELECTED_DATABASE_FILE}" ]; then

    echo
    echo "=================================================="
    echo " NO DATABASE SELECTED"
    echo "=================================================="
    echo
    echo "Run:"
    echo
    echo "db-platform/sybase/assessment/select_database.sh"
    echo

    return 1 2>/dev/null || exit 1

fi

export ASSESSMENT_DATABASE="$(
cat "${SELECTED_DATABASE_FILE}"
)"
