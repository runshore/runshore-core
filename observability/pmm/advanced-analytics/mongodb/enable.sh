#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

source "${SCRIPT_DIR}/runtime.env"

echo
echo "=================================================="
echo " MONGODB ADVANCED ANALYTICS ENABLE"
echo "=================================================="
echo

docker exec "${MONGODB_CONTAINER}" \
mongosh --quiet \
--eval '
db.setProfilingLevel(
  1,
  { slowms: 100 }
)
'

echo
echo "=================================================="
echo " MONGODB ADVANCED ANALYTICS ENABLED"
echo "=================================================="
echo
