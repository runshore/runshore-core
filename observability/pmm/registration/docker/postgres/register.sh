#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo
echo "=================================================="
echo " PMM CLIENT"
echo "=================================================="
echo
# >>> dbplat-pmm-client-ensure >>>
PMM_CLIENT_DIR="$(cd "${SCRIPT_DIR}/../../client" && pwd)"
_dbplat_client_name="$(bash -c '. "$1/runtime.env" >/dev/null 2>&1; printf %s "${PMM_CLIENT_CONTAINER:-pmm-client}"' _ "${PMM_CLIENT_DIR}")"
if docker inspect -f '{{.State.Running}}' "${_dbplat_client_name}" 2>/dev/null | grep -q true; then
    echo "[OK] PMM client already running -- kept (other databases stay registered)"
else
    bash "${PMM_CLIENT_DIR}/deploy.sh"
fi
# <<< dbplat-pmm-client-ensure <<<


echo
echo "=================================================="
echo " PMM CLIENT VALIDATION"
echo "=================================================="
echo
# >>> dbplat-pmm-client-ensure-validate >>>
bash "${PMM_CLIENT_DIR}/validate.sh"
# <<< dbplat-pmm-client-ensure-validate <<<


echo
echo "=================================================="
echo " POSTGRESQL REGISTRATION"
echo "=================================================="
echo

source "${SCRIPT_DIR}/runtime.env"

docker exec "${PMM_CLIENT_CONTAINER}" \
pmm-admin remove postgresql "${POSTGRES_SERVICE_NAME}" \
>/dev/null 2>&1 || true

docker exec "${PMM_CLIENT_CONTAINER}" \
pmm-admin add postgresql \
--service-name "${POSTGRES_SERVICE_NAME}" \
--host "${POSTGRES_HOST}" \
--port "${POSTGRES_PORT}" \
--username "${POSTGRES_USER}" \
--password "${POSTGRES_PASSWORD}" \
--database "${POSTGRES_DATABASE}" \
--query-source=pgstatements
# --database was missing here even though POSTGRES_DATABASE is already
# defined in runtime.env. Confirmed live: without it, PMM's
# postgresql_pgstatements_agent connects to the default "postgres"
# database rather than assessmentdb -- where pg_stat_statements was
# actually enabled -- and sits permanently on AGENT_STATUS_WAITING with
# "sql: no rows in result set" in its own log
# (client/pmm-agent/AGENT_TYPE_QAN_POSTGRESQL_PGSTATEMENTS_AGENT
# <id>.log in `pmm-admin summary`'s output), even though
# postgres_exporter itself reaches Running fine (it isn't
# database-scoped the same way).

echo
echo "=================================================="
echo " REGISTRATION VALIDATION"
echo "=================================================="
echo

bash "${SCRIPT_DIR}/validate.sh"

echo
echo "=================================================="
echo " POSTGRESQL REGISTRATION COMPLETE"
echo "=================================================="
echo
