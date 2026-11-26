#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"
ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"
cd "${ROOT_DIR}"
source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"
echo
echo "========================================"
echo " PostgreSQL Monitoring User"
echo "========================================"
PRIMARY_POD="$(
kubectl get pods \
    -n "${POSTGRES_NAMESPACE}" \
    -l cnpg.io/cluster="${POSTGRES_CLUSTER_NAME}" \
    -o jsonpath='{.items[0].metadata.name}'
)"
[[ -n "${PRIMARY_POD}" ]] || {
    echo "[ERROR] Unable to locate PostgreSQL primary pod."
    exit 1
}
MONITOR_USER="${POSTGRES_MONITOR_USER:-monitor}"
MONITOR_PASSWORD="${POSTGRES_MONITOR_PASSWORD:-monitor}"
echo "[INFO] Ensuring monitoring role '${MONITOR_USER}' exists..."
kubectl exec \
    -n "${POSTGRES_NAMESPACE}" \
    "${PRIMARY_POD}" \
    -- psql -U postgres -v ON_ERROR_STOP=1 -c "
DO \$\$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_roles
        WHERE rolname='${MONITOR_USER}'
    ) THEN
        CREATE ROLE ${MONITOR_USER}
            LOGIN
            PASSWORD '${MONITOR_PASSWORD}';
    END IF;
END
\$\$;
GRANT pg_monitor TO ${MONITOR_USER};
ALTER ROLE ${MONITOR_USER}
    SET search_path = pg_catalog;
"
echo
echo "[PASS] Monitoring role is ready."
echo
kubectl exec \
    -n "${POSTGRES_NAMESPACE}" \
    "${PRIMARY_POD}" \
    -- psql -U postgres \
       -c "\du ${MONITOR_USER}"
