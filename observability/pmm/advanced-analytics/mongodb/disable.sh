#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

source "${SCRIPT_DIR}/runtime.env"

docker exec "${MONGODB_CONTAINER}" \
mongosh --quiet \
--eval '
db.setProfilingLevel(0)
'

echo
echo "=================================================="
echo " MONGODB ADVANCED ANALYTICS DISABLED"
echo "=================================================="
echo
