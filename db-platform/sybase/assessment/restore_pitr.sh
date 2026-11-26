#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../.." && pwd
)"

INTERACTIVE=false

if [ "${1:-}" = "-i" ]; then
    INTERACTIVE=true
    shift
fi

ASSESSMENT_DIR="${1:?assessment path required}"

echo
echo "=================================================="
echo " SYBASE PITR RECOVERY"
echo "=================================================="
echo

###############################################################################
# LOAD REQUIRED LOGS
###############################################################################

"${SCRIPT_DIR}/load_tlogs.sh"

###############################################################################
# RECOVERY COMPLETION
###############################################################################

"${SCRIPT_DIR}/online_database.sh"

###############################################################################
# VALIDATION SNAPSHOT
###############################################################################

if [ -f "${SCRIPT_DIR}/execute_sql.sh" ]; then

    "${SCRIPT_DIR}/execute_sql.sh" \
    "${ASSESSMENT_DIR}" \
    evidence.sql \
    06_recovery.txt

fi

echo
echo "=================================================="
echo " PITR RECOVERY COMPLETE"
echo "=================================================="
echo

