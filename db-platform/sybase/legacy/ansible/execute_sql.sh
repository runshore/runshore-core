#!/usr/bin/env bash

set -Eeuo pipefail

#ASSESSMENT_DIR="${1:?assessment path required}"
SQL_NAME="${2:?sql file required}"
EVIDENCE_FILE="${3:-}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/load_selected_database.sh"

INPUT_SQL="${ASSESSMENT_DIR}/${SQL_NAME}"

RENDER_DIR="${ROOT_DIR}/runtime/rendered/sybase"
RENDERED_SQL="${RENDER_DIR}/${SQL_NAME}"

mkdir -p "${RENDER_DIR}"

"${ROOT_DIR}/db-platform/common/rendering/render_sql.sh" \
sybase \
"${INPUT_SQL}" \
"${RENDERED_SQL}"

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m copy \
-a "src=${RENDERED_SQL} dest=/tmp/${SQL_NAME} owner=sybase group=sybase mode=0600"

OUTPUT="$(
docker exec "${SYBASE_CONTAINER}" \
bash -c "
su - sybase -c '
. ~/.sybase_env >/dev/null 2>&1

isql \
-b \
-w180 \
-Usa \
-PSybase123 \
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

    echo
    echo "Evidence Written:"
    echo "${EVIDENCE_DIR}/${EVIDENCE_FILE}"
    echo

fi

