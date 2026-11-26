#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

SYBASE_ROOT="$(
    cd "${SCRIPT_DIR}/../.." && pwd
)"

ASSESSMENT_ENV="${SYBASE_ROOT}/assessment/assessment.env"

if [[ -f "${ASSESSMENT_ENV}" ]]; then
    # shellcheck disable=SC1090
    source "${ASSESSMENT_ENV}"
fi

CONTAINER="${SYBASE_CONTAINER:-sybase-assessment}"
SERVER="${SYBASE_SERVER:-SYBASE}"
# ASE sa login: from the environment (SYBASE_SA_PASSWORD, e.g. assessment.env) when set, otherwise the password the image was
# built with (db-platform/sybase/common/ase_image_password.sh). No password is written here.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../common" && pwd)/ase_image_password.sh"
PASSWORD="${SYBASE_SA_PASSWORD:-$(dbplat_ase_image_password || true)}"
if [[ -z "${PASSWORD}" ]]
then
    echo "[FAIL] No ASE password: set it in the environment, or check SY_CFG_ASE_PASSWORD in" >&2
    echo "       db-platform/sybase/image/response-file.txt." >&2
    exit 1
fi
DATABASE="${ASSESSMENT_DATABASE:-assessmentdb}"

echo "[INFO] Validating Sybase Docker assessment environment..."
echo "[INFO] Container : ${CONTAINER}"
echo "[INFO] Database  : ${DATABASE}"

if ! docker inspect "${CONTAINER}" >/dev/null 2>&1; then
    echo "[FAIL] Container does not exist: ${CONTAINER}"
    exit 1
fi

RUNNING="$(
    docker inspect \
        --format '{{.State.Running}}' \
        "${CONTAINER}" \
        2>/dev/null || true
)"

if [[ "${RUNNING}" != "true" ]]; then
    echo "[FAIL] Container is not running: ${CONTAINER}"
    exit 1
fi

SQL_FILE="/tmp/assessment_validation_$$.sql"
OUTPUT_FILE="/tmp/assessment_validation_$$.out"

cleanup() {
    docker exec "${CONTAINER}" rm -f "${SQL_FILE}" >/dev/null 2>&1 || true
    rm -f "${OUTPUT_FILE}"
}

trap cleanup EXIT

docker exec -i "${CONTAINER}" \
    bash -c "cat > '${SQL_FILE}'" <<SQL

use master
go

set nocount on
go

select count(*)
from sysdatabases
where name='${DATABASE}'
go
SQL

docker exec "${CONTAINER}" bash -c "
    chown sybase:sybase '${SQL_FILE}'
    chmod 600 '${SQL_FILE}'
"

# dbplat-ase-stdin-login: the password goes to the container on stdin, then to su on stdin.
if ! printf '%s\n' "${PASSWORD}" | docker exec -i "${CONTAINER}" bash -c "
    IFS= read -r ase_pw
    printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
        IFS= read -r ase_pw
        export LANG=C
        export LC_ALL=C
        source /opt/sap/SYBASE.sh >/dev/null 2>&1
        isql -b -w180 -Usa -P\"\${ase_pw}\" -S\"${SERVER}\" -i \"${SQL_FILE}\"
    '
" > "${OUTPUT_FILE}" 2>&1; then
    cat "${OUTPUT_FILE}"
    echo "[FAIL] Unable to validate assessment database."
    exit 1
fi

cat "${OUTPUT_FILE}"

DATABASE_EXISTS="$(
    tr -d '\r' < "${OUTPUT_FILE}" |
    awk '
        /^[[:space:]]*[0-9]+[[:space:]]*$/ {
            gsub(/[[:space:]]/, "", $0)
            value=$0
        }
        END {
            if (value != "")
                print value
        }
    '
)"

if [[ "${DATABASE_EXISTS}" != "1" ]]; then
    echo "[FAIL] Assessment database does not exist: ${DATABASE}"
    exit 1
fi

echo "[PASS] Assessment database exists: ${DATABASE}"
echo "[PASS] Sybase Docker assessment environment is valid."
