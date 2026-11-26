#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

source "${SCRIPT_DIR}/runtime.env"

echo
echo "=================================================="
echo " POSTGRESQL PMM3 VALIDATION"
echo "=================================================="
echo

docker exec "${PMM_CLIENT_CONTAINER}" \
pmm-admin status

echo

docker exec "${PMM_CLIENT_CONTAINER}" \
pmm-admin list | grep -E \
"postgres-assessment|postgres_exporter|postgresql_pgstatements_agent" \
|| true

echo
echo "=================================================="
echo " POSTGRESQL PMM3 VALIDATED"
echo "=================================================="
echo
