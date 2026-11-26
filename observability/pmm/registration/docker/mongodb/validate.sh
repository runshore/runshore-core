#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

source "${SCRIPT_DIR}/runtime.env"

echo
echo "=================================================="
echo " MONGODB PMM3 VALIDATION"
echo "=================================================="
echo

echo "--------------------------------------------------"
echo " PMM STATUS"
echo "--------------------------------------------------"

docker exec "${PMM_CLIENT_CONTAINER}" \
pmm-admin status

echo
echo "--------------------------------------------------"
echo " MONGODB SERVICE"
echo "--------------------------------------------------"

docker exec "${PMM_CLIENT_CONTAINER}" \
pmm-admin list | grep -E \
"mongodb-assessment|mongodb_exporter" \
|| true

echo
echo "--------------------------------------------------"
echo " MONGODB VERSION"
echo "--------------------------------------------------"

docker exec "${MONGODB_CONTAINER}" \
mongosh --quiet --eval "db.version()"

echo
echo "=================================================="
echo " MONGODB PMM3 VALIDATED"
echo "=================================================="
echo
