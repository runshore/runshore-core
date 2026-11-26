#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "${SCRIPT_DIR}/runtime.env"

echo
echo "=================================================="
echo " PMM CLIENT DESTROY"
echo "=================================================="
echo

docker rm -f -v "${PMM_CLIENT_CONTAINER}" >/dev/null 2>&1 || true

echo
echo "=================================================="
echo " PMM CLIENT DESTROYED"
echo "=================================================="
echo
