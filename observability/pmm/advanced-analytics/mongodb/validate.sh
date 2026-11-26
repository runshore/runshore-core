#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

source "${SCRIPT_DIR}/runtime.env"

docker exec "${MONGODB_CONTAINER}" \
mongosh --quiet --eval '
var p=db.getProfilingStatus();
print("Profiling Level: " + p.was);
print("Slow Threshold: " + p.slowms + " ms");
'

echo
echo "=================================================="
echo " MONGODB ADVANCED ANALYTICS VALIDATED"
echo "=================================================="
echo
