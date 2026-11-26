#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/postgres/assessment/assessment.env"

docker exec "${POSTGRES_CONTAINER}" psql -U postgres -d "${ASSESSMENT_DATABASE}" -c "DELETE FROM customer_orders;"

echo
echo "=================================================="
echo " LOGICAL FAILURE INJECTED"
echo "=================================================="
echo
