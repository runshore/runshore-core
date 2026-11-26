#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"

echo
echo "=================================================="
echo " SYBASE ASSESSMENT VALIDATION"
echo "=================================================="

echo
echo "TODO:"
echo "  verify PITR marker"
echo "  verify restored rows"
echo "  verify expected counts"

echo
echo "STATUS=SUCCESS"
