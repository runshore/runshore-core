#!/usr/bin/env bash
set -Eeuo pipefail

NRI_DB_CONTAINER="newrelic-sybase-nridb"

echo "=================================================="
echo " UNREGISTER SYBASE FROM NEW RELIC (nri-db)"
echo "=================================================="

# runshore-containerd-no-docker: the helper container is a rootful Podman container (see register.sh)
sudo -n podman rm -f -v "${NRI_DB_CONTAINER}" >/dev/null 2>&1 || true

echo "[OK] Container removed."
