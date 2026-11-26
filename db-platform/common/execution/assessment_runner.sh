#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"

ASSESSMENT_FILE="${ASSESSMENT_DIR}/assessment.yaml"

echo
echo "=================================================="
echo " DATABASE ASSESSMENT PLATFORM"
echo "=================================================="

echo
echo "Assessment:"
echo "  ${ASSESSMENT_FILE}"

echo
echo "Phases:"
grep '^  - ' "${ASSESSMENT_FILE}" | sed 's/^  - /  /'

echo
echo "=================================================="
echo " ASSESSMENT LOADED"
echo "=================================================="
