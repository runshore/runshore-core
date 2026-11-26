#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Sybase ASE Local Platform Deployment
#
# Source of truth for the local Sybase ASE runtime.
#
# Properties:
#   - Idempotent
#   - Self-healing
#   - Validates prerequisites
#   - Converges Docker network
#   - Converges ASE container
#   - Waits for ASE readiness
###############################################################################

CONTAINER_NAME="${SYBASE_CONTAINER:-sybase-assessment}"
IMAGE_NAME="${SYBASE_IMAGE:-sybase-ase-installed:latest}"
NETWORK_NAME="${DOCKER_NETWORK:-assessment-net}"

ASE_PORT="${ASE_PORT:-5000}"

SYBASE_PROFILE="${SYBASE_PROFILE:-/opt/sap/SYBASE.sh}"
SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_USER="${SYBASE_USER:-sa}"
# ASE sa login: from the environment when set, otherwise the password the image was
# built with (db-platform/sybase/common/ase_image_password.sh). No password is written here.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../common" && pwd)/ase_image_password.sh"
SYBASE_PASSWORD="${SYBASE_PASSWORD:-$(dbplat_ase_image_password || true)}"
if [[ -z "${SYBASE_PASSWORD}" ]]
then
    echo "[FAIL] No ASE password: set it in the environment, or check SY_CFG_ASE_PASSWORD in" >&2
    echo "       db-platform/sybase/image/response-file.txt." >&2
    exit 1
fi

###############################################################################
# ERROR HANDLING
###############################################################################

on_error()
{
    local exit_code=$?
    local line_number="${1:-unknown}"

    echo
    echo "=================================================="
    echo " SYBASE PLATFORM DEPLOYMENT FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Exit code : ${exit_code}"
    echo "[FAIL] Line      : ${line_number}"
    echo

    docker ps -a \
        --filter "name=^/${CONTAINER_NAME}$" \
        --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}' \
        2>/dev/null || true

    echo
    echo "[INFO] Recent Sybase logs:"
    docker logs --tail 100 "${CONTAINER_NAME}" 2>/dev/null || true

    exit "${exit_code}"
}

trap 'on_error ${LINENO}' ERR

###############################################################################
# HELPERS
###############################################################################

ase_ready()
{
    # dbplat-ase-stdin-login: the password goes to the container on stdin, then to su on stdin.
    printf '%s\n' "${SYBASE_PASSWORD}" |
    docker exec -i "${CONTAINER_NAME}" bash -c "
IFS= read -r ase_pw
cat > /tmp/ase-readiness.sql <<'SQL'
select 1
go
SQL

chown sybase:sybase /tmp/ase-readiness.sql

printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
IFS= read -r ase_pw
export LANG=C
source ${SYBASE_PROFILE} >/dev/null 2>&1
isql \
    -b \
    -U${SYBASE_USER} \
    -P\"\${ase_pw}\" \
    -S${SYBASE_SERVER} \
    -i /tmp/ase-readiness.sql \
    >/dev/null 2>&1
'
"
}

wait_for_ase()
{
    local attempt

    echo "[INFO] Waiting for Sybase ASE readiness..."

    for ((attempt=1; attempt<=90; attempt++))
    do
        if ase_ready
        then
            echo "[PASS] Sybase ASE responding."
            return 0
        fi

        sleep 2
    done

    echo "[FAIL] Sybase ASE failed readiness validation."
    return 1
}

###############################################################################
# BANNER
###############################################################################

echo
echo "=================================================="
echo " SYBASE PLATFORM DEPLOYMENT"
echo "=================================================="
echo

###############################################################################
# PREREQUISITES
###############################################################################

echo "[INFO] Validating prerequisites..."

command -v docker >/dev/null 2>&1 || {
    echo "[FAIL] Docker CLI is not installed."
    exit 1
}

docker info >/dev/null 2>&1 || {
    echo "[FAIL] Docker daemon is unavailable."
    exit 1
}

# >>> dbplat-sybase-build-if-missing >>>
# Sybase is SAP software: the image is built on this machine from the client's own
# installer (folder set in setup / ADMIN as "SAP ASE Installer Folder").
if ! docker image inspect "${IMAGE_NAME}" >/dev/null 2>&1; then
    echo "[INFO] Sybase image ${IMAGE_NAME} not found on this machine."
    echo "[INFO] Building it from your SAP ASE installer (first time only; this can take a while)..."
    if ! SYBASE_IMAGE="${IMAGE_NAME}" bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../image" && pwd)/build.sh"; then
        echo
        echo "[FAIL] The Sybase image could not be built."
        echo "       Sybase is SAP software, so the platform builds it from your own SAP installer:"
        echo "         1. Download ASE_Suite.linuxamd64.tgz from SAP with your licence (see docs/sybase-image.md)."
        echo "         2. In setup or ADMIN, set \"SAP ASE Installer Folder\" to the folder that holds it."
        echo "         3. Press DEPLOY again."
        exit 1
    fi
fi
# <<< dbplat-sybase-build-if-missing <<<

echo "[PASS] Docker and Sybase image available."

###############################################################################
# DOC# DOC# DOC# DOC# DOC# DOC# DOC# DOC# DOC# DOC# DOC# DOC# DOC# DOC# DOC# DOC# D#############

echo "[INFO] Converging Docker network: ${NETWORK_NAME}"

docker network inspect "${NETWORK_NAME}" >/dev/null 2>&1 || \
    docker network create "${NETWORK_NAME}" >/dev/null

docker network inspect "${NETWORK_NAME}" >/dev/null

echo "[PASS] Docker network ready."

###############################################################################
# CONVERGE CONTAINER
###############################################################################

echo "[INFO] Converging Sybase container: ${CONTAINER_NAME}"

if docker ps -a \
    --format '{{.Names}}' |
    grep -qx "${CONTAINER_NAME}"
then
    echo "[INFO] Removing existing Sybase container..."
    docker rm -f -v "${CONTAINER_NAME}" >/dev/null
fi

echo "[INFO] Deploying ${IMAGE_NAME}..."

# dbplat-sybase-locale: SAP isql does not know C.UTF-8 -- the whole container runs with LANG=C
docker run -d \
    --name "${CONTAINER_NAME}" \
    --hostname "sybase-image-builder" \
    --restart unless-stopped \
    -e LANG=C \
    -e LC_ALL=C \
    --network "${NETWORK_NAME}" \
    -p "${ASE_PORT}:5000" \
    "${IMAGE_NAME}" \
    bash -c "
        source ${SYBASE_PROFILE}
        exec /opt/sap/ASE-16_1/install/RUN_SYBASE
    " \
    >/dev/null

###############################################################################
# VALIDATE CONTAINER
###############################################################################

docker ps \
    --format '{{.Names}}' |
    grep -qx "${CONTAINER_NAME}" || {
        echo "[FAIL] Sybase container is not running."
        exit 1
    }

echo "[PASS] Sybase container running."

###############################################################################
# ASE READINESS
###############################################################################

wait_for_ase

###############################################################################
# DEVICE INITIALIZATION
###############################################################################

# device_init.sql exists in this same directory and is real/correct
# (creates data_dev, log_dev, tempdb_data_dev, tempdb_log_dev, idempotent
# via "if not exists" checks against master..sysdevices) but was never
# actually called from here -- confirmed via a full grep of both this
# file and its .bak. Sybase's assessment (db-platform/sybase/assessment/
# docker/run_assessment.sh) assumes data_dev/log_dev already exist and
# fails with "There is no disk named 'data_dev'" otherwise. This
# apparently went unnoticed because Sybase persists its devices across
# container restarts via its volume, so a container/volume that had
# these created once (e.g. manually, during earlier validation) kept
# working -- only a genuinely fresh deploy exposes the gap.
#
# export LANG=C below: confirmed live that isql can fail entirely with
# "context allocation routine failed... Locale name doesn't exist in
# your /opt/sap/locales/locales.dat file" if it inherits an unexpected
# LANG value (e.g. C.UTF-8) from the invoking shell -- not present in
# ase_ready()'s original version either, added there too for the same
# reason.
echo
echo "[INFO] Initializing ASE devices (data_dev, log_dev, tempdb devices)..."

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Was missing entirely -- confirmed live root cause of every DISK INIT
# in device_init.sql failing with "encountered an error while
# attempting to open/create the physical file for device
# '/sybase/data/data_dev.dat'" (and the same for log/temp): DISK INIT
# needs its target directory to already exist and be writable, and
# nothing created these first. Matches the same fix already applied to
# db-platform/sybase/assessment/docker/run_assessment.sh and
# prepare_assessment.sh -- this file was missed when that fix went in.
docker exec "${CONTAINER_NAME}" bash -c '
mkdir -p /sybase/data /sybase/log /sybase/temp /sybase/backups
chmod 777 /sybase/data /sybase/log /sybase/temp /sybase/backups
'

docker cp "${SCRIPT_DIR}/device_init.sql" "${CONTAINER_NAME}:/tmp/device_init.sql" >/dev/null

# Was unconditionally printing [PASS] regardless of what actually
# happened -- confirmed live: every DISK INIT call failed with a real
# Sybase "Msg 5123" error, isql itself still exited 0 (SQL-level errors
# don't make isql itself fail), and the script printed
# "[PASS] ASE devices initialized." right past all of it. Capturing the
# output and checking for Sybase's own "Msg " error-line prefix instead
# of trusting the shell exit code alone.
DEVICE_INIT_OUTPUT="$(
# dbplat-ase-stdin-login: the password goes to the container on stdin, then to su on stdin.
printf '%s\n' "${SYBASE_PASSWORD}" |
docker exec -i "${CONTAINER_NAME}" bash -c "
IFS= read -r ase_pw
chown sybase:sybase /tmp/device_init.sql

printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
IFS= read -r ase_pw
export LANG=C
source ${SYBASE_PROFILE} >/dev/null 2>&1
isql \
    -b \
    -U${SYBASE_USER} \
    -P\"\${ase_pw}\" \
    -S${SYBASE_SERVER} \
    -i /tmp/device_init.sql
'
" 2>&1
)"

echo "${DEVICE_INIT_OUTPUT}"

if echo "${DEVICE_INIT_OUTPUT}" | grep -q "^Msg [0-9]"; then
    echo "[FAIL] ASE device initialization reported real Sybase errors (see Msg lines above)."
    exit 1
fi

echo "[PASS] ASE devices initialized."

###############################################################################
# FINAL VALIDATION
###############################################################################

echo "[INFO] Performing final ASE validation..."

ase_ready

echo "[PASS] ASE connectivity verified."

###############################################################################
# SUMMARY
###############################################################################

echo
echo "=================================================="
echo " SYBASE PLATFORM READY"
echo "=================================================="
echo
echo "Container      : ${CONTAINER_NAME}"
echo "Image          : ${IMAGE_NAME}"
echo "Server         : ${SYBASE_SERVER}"
echo "Port           : ${ASE_PORT}"
echo "Docker Network : ${NETWORK_NAME}"
echo
echo "[PASS] Sybase platform converged."
echo
echo "=================================================="
echo
