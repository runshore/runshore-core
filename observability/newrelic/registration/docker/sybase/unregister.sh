#!/usr/bin/env bash
set -Eeuo pipefail

NRI_DB_CONTAINER="newrelic-sybase-nridb"

echo "=================================================="
echo " UNREGISTER SYBASE FROM NEW RELIC (nri-db)"
echo "=================================================="

docker rm -f -v "${NRI_DB_CONTAINER}" >/dev/null 2>&1 || true

echo "[OK] Container removed."
UNREGEOF

chmod +x unregister.sh
echo "unregister.sh written."

