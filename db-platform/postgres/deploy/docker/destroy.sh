#!/usr/bin/env bash
set -euo pipefail

__DESTROY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "${__DESTROY_ROOT}/shared/lib/idempotent_destroy.sh"
stop_workload_if_present "${__DESTROY_ROOT}" postgres docker || exit 1

CONTAINER_NAME="postgres-assessment"
PMM_CLIENT_CONTAINER="pmm-client"

echo "=== [POSTGRES LIFECYCLE GUARDRAIL] RUNNING PRE-FLIGHT TEARDOWN CHECKS ==="

# 1. Guardrail Check: Verify if registered inside PMM client context
if docker ps --format '{{.Names}}' | grep -q "^${PMM_CLIENT_CONTAINER}$"; then
    echo "[INFO] Checking Percona Monitoring inventory status..."
    if docker exec -i "$PMM_CLIENT_CONTAINER" pmm-admin list 2>/dev/null | grep -i "postgres" | grep -qE "running|connected"; then
        echo "[ERROR] Denied! Postgres is still actively registered in PMM." >&2
        echo "[ERROR] Run 'Unregister' from the Observability Suite panel first." >&2
        exit 1
    fi
fi

# 2. Guardrail Check: Verify if active workload pid exists
if [ -f "/tmp/postgres_workload.pid" ]; then
    PID=$(cat "/tmp/postgres_workload.pid")
    if kill -0 "$PID" 2>/dev/null; then
        echo "[ERROR] Denied! A background evaluation workload (PID: $PID) is currently running." >&2
        echo "[ERROR] Stop the deterministic workload stream before destroying the platform." >&2
        exit 1
    fi
fi

echo "[INFO] Guardrails passed. Destroying container environment safely..."
docker rm -f -v "$CONTAINER_NAME" 2>/dev/null || true
echo "[SUCCESS] Postgres container cluster environment decommissioned."
