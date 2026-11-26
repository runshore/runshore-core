#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT="${1:?assessment required}"

DATE_DIR="$(date +%Y%m%d)"

EVIDENCE_DIR="runtime/evidence/${ASSESSMENT}/${DATE_DIR}"

mkdir -p "${EVIDENCE_DIR}"

cat > "${EVIDENCE_DIR}/assessment.json" <<JSON
{
  "assessment": "${ASSESSMENT}",
  "timestamp": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
}
JSON

echo
echo "=================================================="
echo " EVIDENCE GENERATED"
echo "=================================================="

echo "${EVIDENCE_DIR}"
