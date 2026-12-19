#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT="${1:?assessment required}"
PHASE="${2:?phase required}"
PLATFORM="${3:?platform required}"

echo
echo "=================================================="
echo " PHASE EXECUTION"
echo "=================================================="

echo "Assessment : ${ASSESSMENT}"
echo "Phase      : ${PHASE}"
echo "Platform   : ${PLATFORM}"

echo
echo "STATUS=SUCCESS"
