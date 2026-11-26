#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"
SQL_NAME="${2:?sql file required}"
EVIDENCE_FILE="${3:-}"

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${SCRIPT_DIR}/docker/load_selected_database.sh"

# ASE sa password: SYBASE_SA_PASSWORD from shared/env/sybase.env and assessment.env above
# (environment, else the image's build value). It reaches isql on stdin only.
if [[ -z "${SYBASE_SA_PASSWORD:-}" ]]
then
    echo "[FAIL] No ASE password: set it in the environment, or check SY_CFG_ASE_PASSWORD in" >&2
    echo "       db-platform/sybase/image/response-file.txt." >&2
    exit 1
fi

SYBASE_CONTAINER="sybase-assessment"

INPUT_SQL="${ASSESSMENT_DIR}/${SQL_NAME}"

RENDER_DIR="${ROOT_DIR}/runtime/rendered/sybase"
RENDERED_SQL="${RENDER_DIR}/${SQL_NAME}"

mkdir -p "${RENDER_DIR}"

"${ROOT_DIR}/database-platforms/common/rendering/render_sql.sh" \
sybase \
"${INPUT_SQL}" \
"${RENDERED_SQL}"

docker cp \
"${RENDERED_SQL}" \
"${SYBASE_CONTAINER}:/tmp/${SQL_NAME}"

OUTPUT="$(
# dbplat-ase-stdin-login: the password goes to the container on stdin, then to su on stdin.
printf '%s\n' "${SYBASE_SA_PASSWORD}" |
docker exec -i "${SYBASE_CONTAINER}" \
bash -c "
IFS= read -r ase_pw
printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
IFS= read -r ase_pw
source /opt/sap/SYBASE.sh >/dev/null 2>&1

isql \
-b \
-w180 \
-Usa \
-P\"\${ase_pw}\" \
-SSYBASE \
-D${ASSESSMENT_DATABASE} \
-i /tmp/${SQL_NAME}
'
"
)"

echo "${OUTPUT}"

if [ -n "${EVIDENCE_FILE}" ]; then

    EVIDENCE_DIR="${ASSESSMENT_RUNTIME_DIR}/evidence"

    mkdir -p "${EVIDENCE_DIR}"

    {
        echo "=================================================="
        echo "${SQL_NAME}"
        echo "=================================================="
        echo
        echo "${OUTPUT}"
        echo
    } > "${EVIDENCE_DIR}/${EVIDENCE_FILE}"

fi
