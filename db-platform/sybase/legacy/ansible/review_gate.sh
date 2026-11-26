#!/usr/bin/env bash

set -Eeuo pipefail

INTERACTIVE="${1:-false}"
TITLE="${2:-REVIEW CHECKPOINT}"

if [ "${INTERACTIVE}" != "true" ]; then
    exit 0
fi

echo
echo "=================================================="
echo " ${TITLE}"
echo "=================================================="
echo
echo "Review evidence if required."
echo
echo "Press ENTER to continue..."
read -r
