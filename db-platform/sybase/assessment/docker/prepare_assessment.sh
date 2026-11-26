#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${SCRIPT_DIR}/load_selected_database.sh"

CONTAINER_NAME="${SYBASE_CONTAINER:-sybase-assessment}"
SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
# ASE sa login: from the environment when set, otherwise the password the image was
# built with (db-platform/sybase/common/ase_image_password.sh). No password is written here.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../common" && pwd)/ase_image_password.sh"
SYBASE_SA_PASSWORD="${SYBASE_SA_PASSWORD:-${SYBASE_PASSWORD:-$(dbplat_ase_image_password || true)}}"
if [[ -z "${SYBASE_SA_PASSWORD}" ]]
then
    echo "[FAIL] No ASE password: set it in the environment, or check SY_CFG_ASE_PASSWORD in" >&2
    echo "       db-platform/sybase/image/response-file.txt." >&2
    exit 1
fi
ASSESSMENT_DATABASE="${ASSESSMENT_DATABASE:-assessmentdb}"

echo
echo "=================================================="
echo " ENSURE ASE STORAGE DEVICES"
echo "=================================================="
echo

docker exec "${CONTAINER_NAME}" bash -c '
    mkdir -p /sybase/data /sybase/log /sybase/temp /sybase/backups
    chmod 777 /sybase/data /sybase/log /sybase/temp /sybase/backups
'

docker cp \
    "${ROOT_DIR}/db-platform/sybase/deploy/docker/device_init.sql" \
    "${CONTAINER_NAME}:/tmp/device_init.sql"

# dbplat-ase-stdin-login: the password goes to the container on stdin, then to su on stdin.
printf '%s\n' "${SYBASE_SA_PASSWORD}" |
docker exec -i "${CONTAINER_NAME}" bash -c '
    IFS= read -r ase_pw
    chown sybase:sybase /tmp/device_init.sql

    printf "%s\n" "${ase_pw}" | su - sybase -c "
        IFS= read -r ase_pw
        export LANG=C
        source /opt/sap/SYBASE.sh >/dev/null 2>&1

        isql \
            -b \
            -w180 \
            -Usa \
            -P\"\${ase_pw}\" \
            -S\"'"${SYBASE_SERVER}"'\" \
            -i /tmp/device_init.sql
    "
'

echo "[OK] ASE storage devices ready."

echo
echo "=================================================="
echo " PREPARE ASSESSMENT"
echo "=================================================="
echo

cat >/tmp/prepare_assessment.sql <<SQL
use master
go

if not exists
(
    select 1
    from sysdatabases
    where name = '${ASSESSMENT_DATABASE}'
)
begin
    create database ${ASSESSMENT_DATABASE}
    on data_dev='500M'
    log on log_dev='200M'
end
go

sp_helpdb ${ASSESSMENT_DATABASE}
go
SQL

docker cp \
    /tmp/prepare_assessment.sql \
    "${CONTAINER_NAME}:/tmp/prepare_assessment.sql"

# dbplat-ase-stdin-login: the password goes to the container on stdin, then to su on stdin.
printf '%s\n' "${SYBASE_SA_PASSWORD}" |
docker exec -i "${CONTAINER_NAME}" bash -c '
    IFS= read -r ase_pw
    printf "%s\n" "${ase_pw}" | su - sybase -c "
        IFS= read -r ase_pw
        export LANG=C
        source /opt/sap/SYBASE.sh >/dev/null 2>&1

        isql \
            -b \
            -w180 \
            -Usa \
            -P\"\${ase_pw}\" \
            -S\"'"${SYBASE_SERVER}"'\" \
            -i /tmp/prepare_assessment.sql
    "
'

rm -f /tmp/prepare_assessment.sql

echo
echo "=================================================="
echo " ASSESSMENT DATABASE READY"
echo "=================================================="
echo
