#!/usr/bin/env bash
set -euo pipefail
# >>> dbplat-sybase-cancel-build >>>
# DESTROY also cancels a Sybase image build still running from a first DEPLOY.
_dbplat_builder="${SYBASE_BUILD_CONTAINER:-sybase-ase-image-builder}"
if docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "${_dbplat_builder}"; then
    echo "[INFO] Cancelling the Sybase image build that was still running..."
    docker rm -f -v "${_dbplat_builder}" >/dev/null 2>&1 || true
    echo "[OK] Sybase image build cancelled (the next DEPLOY starts it again)."
fi
# <<< dbplat-sybase-cancel-build <<<

__DESTROY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "${__DESTROY_ROOT}/shared/lib/idempotent_destroy.sh"
stop_workload_if_present "${__DESTROY_ROOT}" sybase docker || exit 1

CONTAINER_NAME="sybase-assessment"

echo "=== [SYBASE LIFECYCLE GUARDRAIL] RUNNING PRE-FLIGHT TEARDOWN CHECKS ==="

# Guardrail Check: Verify if custom pmm proxy container is still attached
if docker ps --format '{{.Names}}' | grep -q "^sybase-exporter-agent$"; then
    echo "[ERROR] Denied! Sybase is still actively registered in PMM metrics stream." >&2
    echo "[ERROR] Run 'Unregister' from the Observability Suite panel first." >&2
    exit 1
fi

# Guardrail Check: Check workload loop tracking structure
if [ -f "/tmp/sybase_workload.pid" ]; then
    PID=$(cat "/tmp/sybase_workload.pid")
    if kill -0 "$PID" 2>/dev/null; then
        echo "[ERROR] Denied! A background evaluation workload (PID: $PID) is currently running." >&2
        echo "[ERROR] Stop the deterministic workload stream before destroying the platform." >&2
        exit 1
    fi
fi

echo "[INFO] Guardrails passed. Destroying container environment safely..."
docker rm -f -v "$CONTAINER_NAME" 2>/dev/null || true
echo "[SUCCESS] Sybase container cluster environment decommissioned."
