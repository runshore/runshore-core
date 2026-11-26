#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Sybase Docker Assessment Database Resolver
#
# The assessment database defaults to the value declared by assessment.env.
# If a runtime-selected database exists, that value takes precedence.
#
# This keeps the assessment deterministic while retaining compatibility with
# the platform's runtime database-selection contract.
###############################################################################

ROOT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/db-platform/sybase/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"

###############################################################################
# DEFAULT DATABASE
###############################################################################

ASSESSMENT_DATABASE="${ASSESSMENT_DATABASE:-assessmentdb}"

###############################################################################
# OPTIONAL RUNTIME SELECTION
###############################################################################

SELECTED_DATABASE_FILE="${ASSESSMENT_RUNTIME_DIR:-}/selected_database"

if [[ -n "${ASSESSMENT_RUNTIME_DIR:-}" ]] &&
   [[ -f "${SELECTED_DATABASE_FILE}" ]]
then
    selected_database="$(
        tr -d '[:space:]' < "${SELECTED_DATABASE_FILE}"
    )"

    if [[ -n "${selected_database}" ]]
    then
        ASSESSMENT_DATABASE="${selected_database}"
    fi
fi

export ASSESSMENT_DATABASE

###############################################################################
# VALIDATION
###############################################################################

if [[ -z "${ASSESSMENT_DATABASE}" ]]
then
    echo "[FAIL] No Sybase assessment database is configured."
    return 1 2>/dev/null || exit 1
fi

echo "[INFO] Sybase assessment database: ${ASSESSMENT_DATABASE}"
