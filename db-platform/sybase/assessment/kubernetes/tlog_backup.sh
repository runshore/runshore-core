#!/usr/bin/env bash

set -Eeuo pipefail

LABEL="${1:?Transaction-log label required: tlog1|tlog2|tlog3}"

case "${LABEL}" in
    tlog1|tlog2|tlog3)
        ;;
    *)
        echo "[FAIL] Invalid transaction-log label: ${LABEL}" >&2
        exit 1
        ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"

SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_USER="${SYBASE_USER:-sa}"
# ASE login: from the environment when set, otherwise from Secret
# platform-sybase-credentials (db-platform/sybase/common/ase_login.sh).
# No password is written here.
SYBASE_PASSWORD="${SYBASE_PASSWORD:-}"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../common" && pwd)/ase_login.sh"
dbplat_ase_login || exit 1
SYBASE_PROFILE="${SYBASE_PROFILE:-/opt/sap/SYBASE.sh}"

DATABASE="${SYBASE_ASSESSMENT_DATABASE:-assessmentdb}"

BACKUP_DIR="${SYBASE_BACKUP_DIR:-/opt/sap/platform-backup}"
TLOG_FILE="${BACKUP_DIR}/${DATABASE}_${LABEL}.dmp"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="${LOG_DIR}/assessment_${LABEL}_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

fail()
{
    echo "[FAIL] $*" >&2
    exit 1
}

POD="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/instance="${DEPLOYMENT}" \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}'
)"

[[ -n "${POD}" ]] || fail "No running Sybase Pod discovered."

kubectl exec -n "${NAMESPACE}" "${POD}" -c sybase -- \
    bash -c 'pgrep -f "[b]ackupserver" >/dev/null' ||
    fail "ASE Backup Server is not running."

kubectl exec -n "${NAMESPACE}" "${POD}" -c sybase -- \
    rm -f "${TLOG_FILE}"

set +e

OUTPUT="$(
    printf '%s\n' "${SYBASE_PASSWORD}" |
    kubectl exec -i -n "${NAMESPACE}" "${POD}" -c sybase -- bash -c "
IFS= read -r ase_pw
cat >/tmp/platform-tlog.sql <<'SQL'
use master
go

dump transaction ${DATABASE}
to '${TLOG_FILE}'
with init
go
SQL

chown sybase:sybase /tmp/platform-tlog.sql
chmod 600 /tmp/platform-tlog.sql

printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
IFS= read -r ase_pw
export LANG=C
export LC_ALL=C
export INCLUDE=\"\${INCLUDE:-}\"
export LIB=\"\${LIB:-}\"
export LD_LIBRARY_PATH=\"\${LD_LIBRARY_PATH:-}\"

source ${SYBASE_PROFILE} >/dev/null 2>&1

/opt/sap/OCS-16_1/bin/isql \
    -b \
    -w200 \
    -U${SYBASE_USER} \
    -P\"\${ase_pw}\" \
    -S${SYBASE_SERVER} \
    -i /tmp/platform-tlog.sql
'
" 2>&1
)"

RC=$?
set -e

printf '%s\n' "${OUTPUT}"

(( RC == 0 )) || fail "Transaction log dump returned ${RC}."

if printf '%s\n' "${OUTPUT}" |
    grep -Eq '^Msg [0-9]+, Level (1[1-9]|[2-9][0-9]), State '
then
    fail "ASE reported an error during transaction-log backup."
fi

kubectl exec -n "${NAMESPACE}" "${POD}" -c sybase -- \
    test -s "${TLOG_FILE}" ||
    fail "Transaction-log dump was not created."

echo
echo "[PASS] Transaction log backup ${LABEL}:"
echo "       ${TLOG_FILE}"
echo
