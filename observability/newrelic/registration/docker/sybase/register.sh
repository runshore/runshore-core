#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Sybase -> New Relic registration
#
# Community nri-db collector.
# Idempotent: reconciles the ASE monitoring login and replaces the collector.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REGISTER_SCRIPT_DIR="${SCRIPT_DIR}"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../../" && pwd)"

###############################################################################
# Environment
###############################################################################

[ -f "${ROOT_DIR}/shared/env/platform.env" ] && \
    source "${ROOT_DIR}/shared/env/platform.env"

[ -f "${ROOT_DIR}/shared/env/runtime.env" ] && \
    source "${ROOT_DIR}/shared/env/runtime.env"

[ -f "${ROOT_DIR}/shared/env/newrelic.env" ] && \
    source "${ROOT_DIR}/shared/env/newrelic.env"

if [[ -f "${ROOT_DIR}/shared/env/newrelic.local.env" ]]; then
    source "${ROOT_DIR}/shared/env/newrelic.local.env"
fi

###############################################################################
# Runtime configuration
###############################################################################

SYBASE_CONTAINER="${SYBASE_CONTAINER:-sybase-assessment}"
SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_USER="${SYBASE_USER:-sa}"

# Confirmed credential for the currently deployed ASE container.
# ASE sa login: from the environment when set, otherwise the password the image was
# built with (db-platform/sybase/common/ase_image_password.sh). No password is written here.
source "${ROOT_DIR}/db-platform/sybase/common/ase_image_password.sh"
SYBASE_ADMIN_PASSWORD="${SYBASE_ADMIN_PASSWORD:-${SYBASE_SA_PASSWORD:-$(dbplat_ase_image_password || true)}}"
if [[ -z "${SYBASE_ADMIN_PASSWORD}" ]]
then
    echo "[FAIL] No ASE password: set it in the environment, or check SY_CFG_ASE_PASSWORD in" >&2
    echo "       db-platform/sybase/image/response-file.txt." >&2
    exit 1
fi
# dbplat-secret-env: secrets reach docker as "-e NAME" (value taken from this environment),
# never as "-e NAME=value" on the command line.
export SYBASE_ADMIN_PASSWORD

NETWORK_NAME="${DOCKER_NETWORK:-assessment-net}"

NRI_DB_CONTAINER="newrelic-sybase-nridb"
NRI_DB_IMAGE="nri-db-sybase:local"

STATE_DIR="${ROOT_DIR}/runtime/state/newrelic-registration"
BUILD_DIR="${REGISTER_SCRIPT_DIR}/nri-db-build"

MONITOR_PASSWORD_FILE="${STATE_DIR}/sybase-monitoring-password"
ENCRYPTION_PASSWORD_FILE="${STATE_DIR}/nri-db-encryption-password"
PLUGIN_CONFIG="${STATE_DIR}/sybase-plugin.json"

mkdir -p "${STATE_DIR}"

# New Relic licence key: one shared lookup (ADMIN, setup, settings files)
# shellcheck disable=SC1090
source "${ROOT_DIR}/observability/newrelic/lib/licence.sh"
dbplat_newrelic_licence || exit 1   # dbplat-newrelic-licence-shared
: "${NEW_RELIC_ACCOUNT_ID:?NEW_RELIC_ACCOUNT_ID not set}"
: "${NEW_RELIC_INSERT_KEY:?NEW_RELIC_INSERT_KEY not set}"

###############################################################################
# Persistent credentials
###############################################################################

if [[ ! -s "${MONITOR_PASSWORD_FILE}" ]]; then
    umask 077
    openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 30 \
        > "${MONITOR_PASSWORD_FILE}"
    printf '\n' >> "${MONITOR_PASSWORD_FILE}"
fi

if [[ ! -s "${ENCRYPTION_PASSWORD_FILE}" ]]; then
    umask 077
    openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 30 \
        > "${ENCRYPTION_PASSWORD_FILE}"
    printf '\n' >> "${ENCRYPTION_PASSWORD_FILE}"
fi

MONITOR_PASSWORD="$(tr -d '\r\n' < "${MONITOR_PASSWORD_FILE}")"
ENCRYPTION_PASSWORD="$(tr -d '\r\n' < "${ENCRYPTION_PASSWORD_FILE}")"
export MONITOR_PASSWORD
export NRIDB_ENCRYPTION_PASSWORD="${ENCRYPTION_PASSWORD}"

###############################################################################
# Validate Sybase
###############################################################################

echo "==> Validating Sybase container..."

docker inspect "${SYBASE_CONTAINER}" >/dev/null
docker inspect --format '{{.State.Running}}' "${SYBASE_CONTAINER}" | grep -qx true

echo "==> Validating Docker network..."

docker network inspect "${NETWORK_NAME}" >/dev/null

docker network inspect "${NETWORK_NAME}" \
    --format '{{json .Containers}}' |
    grep -Fq '"Name":"'"${SYBASE_CONTAINER}"'"'

echo "[SUCCESS] Sybase container is attached to ${NETWORK_NAME}."

echo "==> Validating administrative ASE connectivity..."

docker exec \
    -e SYBASE_ADMIN_PASSWORD \
    -e "SYBASE_USER=${SYBASE_USER}" \
    -e "SYBASE_SERVER=${SYBASE_SERVER}" \
    "${SYBASE_CONTAINER}" \
    /bin/sh -c '
        export LANG=C
        source /opt/sap/SYBASE.sh >/dev/null 2>&1

        /opt/sap/OCS-16_1/bin/isql \
            -b \
            -U"${SYBASE_USER}" \
            -P"${SYBASE_ADMIN_PASSWORD}" \
            -S"${SYBASE_SERVER}" \
            <<SQL
select @@servername
go
SQL
    '

echo "[SUCCESS] Administrative ASE connectivity confirmed."

###############################################################################
# Reconcile monitoring login and ASE monitoring configuration
###############################################################################

echo "==> Reconciling Sybase New Relic monitoring login..."

set +e

docker exec \
    -e MONITOR_PASSWORD \
    -e SYBASE_ADMIN_PASSWORD \
    -e "SYBASE_USER=${SYBASE_USER}" \
    -e "SYBASE_SERVER=${SYBASE_SERVER}" \
    "${SYBASE_CONTAINER}" \
    /bin/sh -c '
        export LANG=C
        source /opt/sap/SYBASE.sh >/dev/null 2>&1

        # dbplat-sybase-stepb: idempotent login (create if missing, else set password; role if missing)
        printf "%s\n" \
            "use master" \
            "go" \
            "if not exists (select 1 from master..syslogins where name = \"newrelic\")" \
            "exec sp_addlogin newrelic, \"${MONITOR_PASSWORD}\", master" \
            "else" \
            "alter login newrelic with password \"${SYBASE_ADMIN_PASSWORD}\" modify password \"${MONITOR_PASSWORD}\"" \
            "go" \
            "if not exists (select 1 from master..sysloginroles lr, master..syssrvroles r, master..syslogins l where lr.srid = r.srid and lr.suid = l.suid and l.name = \"newrelic\" and r.name = \"mon_role\")" \
            "exec sp_role \"grant\", mon_role, newrelic" \
            "go" \
            "sp_configure \"statement statistics active\", 1" \
            "go" \
            "sp_configure \"enable monitoring\", 1" \
            "go" \
            "sp_configure \"enable stmt cache monitoring\", 1" \
            "go" \
            "sp_configure \"execution time monitoring\", 1" \
            "go" \
            "sp_configure \"statement cache size\", 100" \
            "go" \
            > /tmp/newrelic-sybase-monitor.sql

        /opt/sap/OCS-16_1/bin/isql \
            -b \
            -U"${SYBASE_USER}" \
            -P"${SYBASE_ADMIN_PASSWORD}" \
            -S"${SYBASE_SERVER}" \
            -i /tmp/newrelic-sybase-monitor.sql

        exit $?
    '

MONITOR_RC=$?

set -e

if [[ "${MONITOR_RC}" -ne 0 ]]; then
    echo "[ERROR] Sybase monitoring login/configuration reconciliation failed." >&2
    exit "${MONITOR_RC}"
fi

echo "[SUCCESS] Sybase monitoring login and monitoring configuration reconciled."

###############################################################################
# Validate build directory
###############################################################################

echo "==> Validating nri-db build directory..."

test -d "${BUILD_DIR}"
test -f "${BUILD_DIR}/Dockerfile"
test -f "${BUILD_DIR}/sybase-queries.json"

###############################################################################
# Extract production Sybase JDBC driver
###############################################################################

echo "==> Extracting production Sybase jConnect JDBC driver..."

docker cp \
    "${SYBASE_CONTAINER}:/opt/sap/jConnect-16_1/classes/jconn42.jar" \
    "${BUILD_DIR}/jconn42.jar"

test -s "${BUILD_DIR}/jconn42.jar"

###############################################################################
# Build nri-db image
###############################################################################

echo "==> Building nri-db Sybase collector image..."

docker build \
    --tag "${NRI_DB_IMAGE}" \
    "${BUILD_DIR}"

docker image inspect "${NRI_DB_IMAGE}" >/dev/null

docker run --rm \
    "${NRI_DB_IMAGE}" \
    test -x /app/nri-db/bin/nri-db

docker run --rm \
    "${NRI_DB_IMAGE}" \
    test -s /app/nri-db/lib/jconn42.jar

docker run --rm \
    "${NRI_DB_IMAGE}" \
    test -s /app/nri-db/config/input_sybase.json

docker run --rm \
    "${NRI_DB_IMAGE}" \
    test -s /app/nri-db/config/logging.properties

echo "[SUCCESS] nri-db Sybase image validated."

###############################################################################
# Encrypt monitoring password
###############################################################################

echo "==> Encrypting Sybase monitoring password..."

ENCRYPTED_PASSWORD="$(
    docker run --rm \
        -e NRIDB_ENCRYPTION_PASSWORD \
        -e MONITOR_PASSWORD \
        "${NRI_DB_IMAGE}" \
        /bin/sh -c '/app/nri-db/bin/encrypt-password "$MONITOR_PASSWORD"' |
        grep -E '^ENC\(.*\)$'
)"

test -n "${ENCRYPTED_PASSWORD}"

###############################################################################
# Generate nri-db configuration
###############################################################################

echo "==> Generating nri-db Sybase configuration..."

cat > "${PLUGIN_CONFIG}" <<EOF_CONFIG
{
  "global": {
    "account_id": "${NEW_RELIC_ACCOUNT_ID}",
    "insights_mode": {
      "insights_data_center": "EU",
      "insights_insert_key": "${NEW_RELIC_INSERT_KEY}"
    }
  },
  "agents": [
    {
      "name": "nri-db/sybase",
      "host": "${SYBASE_CONTAINER}",
      "port": 5000,
      "username": "newrelic",
      "password": "${ENCRYPTED_PASSWORD}",
      "inputfile": "/app/nri-db/config/input_sybase.json",
      "useSsl": false
    }
  ]
}
EOF_CONFIG

chmod 600 "${PLUGIN_CONFIG}"

###############################################################################
# Replace collector
###############################################################################

echo "==> Replacing existing nri-db Sybase collector..."

docker rm -f -v "${NRI_DB_CONTAINER}" >/dev/null 2>&1 || true

export NRIA_LICENSE_KEY
docker create \
    --name "${NRI_DB_CONTAINER}" \
    --network "${NETWORK_NAME}" \
    -e NRIDB_ENCRYPTION_PASSWORD \
    -e NRIA_LICENSE_KEY \
    -v "${PLUGIN_CONFIG}:/app/nri-db/config/plugin.json:ro" \
    "${NRI_DB_IMAGE}" \
    /app/nri-db/bin/nri-db

docker start "${NRI_DB_CONTAINER}" >/dev/null

sleep 10

docker inspect \
    --format '{{.State.Running}}' \
    "${NRI_DB_CONTAINER}" |
    grep -qx true

echo "[SUCCESS] nri-db Sybase collector is running."

###############################################################################
# State
###############################################################################

cat > "${STATE_DIR}/sybase-registration.state" <<EOF_STATE
RESOURCE=sybase
OBSERVABILITY=newrelic
COLLECTOR=nri-db
CONTAINER=${NRI_DB_CONTAINER}
IMAGE=${NRI_DB_IMAGE}
NETWORK=${NETWORK_NAME}
SYBASE_CONTAINER=${SYBASE_CONTAINER}
SYBASE_SERVER=${SYBASE_SERVER}
SYBASE_PORT=5000
MONITOR_USER=newrelic
CONFIG=${PLUGIN_CONFIG}
EOF_STATE
