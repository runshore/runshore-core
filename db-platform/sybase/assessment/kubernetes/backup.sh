#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"

SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_BACKUP_SERVER="${SYBASE_BACKUP_SERVER:-SYBASE_BS}"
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
FULL_BACKUP="${BACKUP_DIR}/${DATABASE}_full.dmp"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="${LOG_DIR}/assessment_backup_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

POD=""

fail()
{
    echo "[FAIL] $*" >&2
    exit 1
}

discover_pod()
{
    POD="$(
        kubectl get pods \
            -n "${NAMESPACE}" \
            -l app.kubernetes.io/instance="${DEPLOYMENT}" \
            --field-selector=status.phase=Running \
            -o jsonpath='{.items[0].metadata.name}'
    )"

    [[ -n "${POD}" ]] || fail "No running Sybase Pod discovered."

    kubectl wait \
        --for=condition=Ready \
        pod/"${POD}" \
        -n "${NAMESPACE}" \
        --timeout=120s \
        >/dev/null
}

run_sql()
{
    local sql="$1"
    local output
    local rc

    set +e

    output="$(
        printf '%s\n' "${SYBASE_PASSWORD}" |
        kubectl exec -i -n "${NAMESPACE}" "${POD}" -c sybase -- bash -c "
IFS= read -r ase_pw
cat >/tmp/platform-backup.sql <<'SQL'
${sql}
SQL

chown sybase:sybase /tmp/platform-backup.sql
chmod 600 /tmp/platform-backup.sql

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
    -i /tmp/platform-backup.sql
'
" 2>&1
    )"

    rc=$?
    set -e

    printf '%s\n' "${output}"

    (( rc == 0 )) || fail "isql returned ${rc}."

    if printf '%s\n' "${output}" |
        grep -Eq '^Msg [0-9]+, Level (1[1-9]|[2-9][0-9]), State '
    then
        fail "ASE reported an error."
    fi
}

ensure_backup_server()
{
    echo "[INFO] Validating Backup Server..."

    if kubectl exec -n "${NAMESPACE}" "${POD}" -c sybase -- \
        bash -c 'pgrep -f "[b]ackupserver" >/dev/null'
    then
        echo "[PASS] Backup Server already running."
        return
    fi

    echo "[INFO] Starting ${SYBASE_BACKUP_SERVER}..."

    kubectl exec -n "${NAMESPACE}" "${POD}" -c sybase -- bash -c "
su - sybase -c '
export LANG=C
export LC_ALL=C
export INCLUDE=\"\${INCLUDE:-}\"
export LIB=\"\${LIB:-}\"
export LD_LIBRARY_PATH=\"\${LD_LIBRARY_PATH:-}\"

source ${SYBASE_PROFILE} >/dev/null 2>&1

nohup /opt/sap/ASE-16_1/install/RUN_SYBASE_BS \
    >/opt/sap/ASE-16_1/install/SYBASE_BS.runtime.log \
    2>&1 &

echo \$! >/tmp/platform-sybase-bs.pid
'
"

    for attempt in $(seq 1 30)
    do
        if kubectl exec -n "${NAMESPACE}" "${POD}" -c sybase -- \
            bash -c 'pgrep -f "[b]ackupserver" >/dev/null'
        then
            echo "[PASS] Backup Server running."
            return
        fi

        sleep 2
    done

    echo "[INFO] Backup Server log:"
    kubectl exec -n "${NAMESPACE}" "${POD}" -c sybase -- \
        tail -100 /opt/sap/ASE-16_1/install/SYBASE_BS.runtime.log \
        2>/dev/null || true

    fail "Backup Server failed to start."
}

echo
echo "=================================================="
echo " SYBASE FULL DATABASE BACKUP"
echo "=================================================="
echo

command -v kubectl >/dev/null 2>&1 || fail "kubectl unavailable."

discover_pod
ensure_backup_server

kubectl exec -n "${NAMESPACE}" "${POD}" -c sybase -- bash -c "
mkdir -p '${BACKUP_DIR}'
chown sybase:sybase '${BACKUP_DIR}'
chmod 775 '${BACKUP_DIR}'
rm -f '${FULL_BACKUP}'
"

run_sql "
use master
go

dump database ${DATABASE}
to '${FULL_BACKUP}'
with init
go
"

kubectl exec -n "${NAMESPACE}" "${POD}" -c sybase -- \
    test -s "${FULL_BACKUP}" ||
    fail "Full backup was not created."

echo
echo "[PASS] Full database backup created:"
echo "       ${FULL_BACKUP}"
echo
