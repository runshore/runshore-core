#!/usr/bin/env bash
###############################################################################
# SAP MaxDB container start-up (runs inside the pod as user sdb)
#
# First start : copies the installed data folder to the empty volume, starts the
#               global listener, creates the demo database, loads SAP's tutorial
#               data (schema HOTEL).
# Later starts: starts the listener and brings the existing database online.
# On stop     : takes the database offline cleanly.
#
# Passwords arrive in the environment from a Kubernetes Secret. dbmcli echoes
# every command it runs, so its output is always filtered before it is shown.
###############################################################################
set -uo pipefail

DB="${MAXDB_DATABASE:-DEMODB}"
INSTALL="${MAXDB_INSTALL_PATH:-/opt/sdb/MaxDB}"
GLOBAL_PROG="${MAXDB_GLOBAL_PROG:-/opt/sdb/globalprograms}"
HOME_DIR="${MAXDB_HOME:-/var/opt/sdb}"
SEED="${MAXDB_SEED:-/opt/sdb-seed/var-opt-sdb.tar}"
DATA_PAGES="${MAXDB_DATA_PAGES:-131072}"     # 8 KB pages: 1 GB
LOG_PAGES="${MAXDB_LOG_PAGES:-32768}"        # 8 KB pages: 256 MB
CACHE_PAGES="${MAXDB_CACHE_PAGES:-32768}"    # 8 KB pages: 256 MB
CHECK_SECONDS="${MAXDB_CHECK_SECONDS:-15}"

: "${MAXDB_DBM_USER:?}" "${MAXDB_DBM_PASSWORD:?}"
: "${MAXDB_DBA_USER:?}" "${MAXDB_DBA_PASSWORD:?}"

CREATED="${HOME_DIR}/.runshore-database-created"
STARTED="${HOME_DIR}/.runshore-creation-started"
VOLUMES="${HOME_DIR}/volumes/${DB}"
DBMCLI="${INSTALL}/bin/dbmcli"
LISTENER="${GLOBAL_PROG}/bin/sdbgloballistener"

hide_secrets()
{
    local line
    while IFS= read -r line || [[ -n "${line}" ]]; do
        line="${line//"${MAXDB_DBM_PASSWORD}"/********}"
        printf '%s\n' "${line//"${MAXDB_DBA_PASSWORD}"/********}"
    done
}

dbm() { "${DBMCLI}" -d "${DB}" -u "${MAXDB_DBM_USER},${MAXDB_DBM_PASSWORD}" "$@" 2>&1 | hide_secrets; }

is_online() { dbm db_state | grep -qw ONLINE; }

create_database()
{
    local script output
    if [[ -e "${STARTED}" ]]; then
        echo "[FAIL] An earlier database creation did not finish, so this volume is incomplete."
        echo "       The first error is in the previous log: kubectl logs --previous (same pod)."
        echo "       It holds no usable data. Run destroy.sh, then deploy.sh again."
        return 1
    fi
    mkdir -p "${VOLUMES}" || return 1
    : > "${STARTED}"
    script="$(mktemp)" || return 1
    chmod 600 "${script}"
    cat > "${script}" <<DBM
db_create ${DB} ${MAXDB_DBM_USER},${MAXDB_DBM_PASSWORD}
param_startsession
param_init OLTP
param_put CacheMemorySize ${CACHE_PAGES}
param_put MaxDataVolumes 64
param_put MaxUserTasks 20
param_checkall
param_commitsession
param_addvolume 1 DATA ${VOLUMES}/DISKD0001 F ${DATA_PAGES}
param_addvolume 1 LOG ${VOLUMES}/DISKL0001 F ${LOG_PAGES}
db_admin
db_activate ${MAXDB_DBA_USER},${MAXDB_DBA_PASSWORD}
load_systab
auto_update_statistics ON
auto_extend ON
load_tutorial
db_execute SET LOG AUTO OVERWRITE ON
DBM
    echo "[INFO] Creating database ${DB} (data ${DATA_PAGES} pages, log ${LOG_PAGES} pages of 8 KB)..."
    output="$("${DBMCLI}" -i "${script}" 2>&1 | hide_secrets)"
    rm -f "${script}"
    printf '%s\n' "${output}"
    if grep -q '^ERR' <<<"${output}"; then
        echo "[FAIL] MaxDB reported an error while creating ${DB} (see ERR above)."
        return 1
    fi
    is_online || { echo "[FAIL] ${DB} is not ONLINE after creation."; return 1; }
    mv -- "${STARTED}" "${CREATED}"
    echo "[PASS] Database ${DB} created."
}

stop_all()
{
    echo "[INFO] Stopping: taking ${DB} offline..."
    dbm db_offline
    "${LISTENER}" -all stop
    echo "[INFO] Stopped."
    exit 0
}

if [[ ! -e "${HOME_DIR}/.runshore-seeded" ]]; then
    echo "[INFO] Empty volume: copying the installed MaxDB data folder..."
    tar -xf "${SEED}" -C "${HOME_DIR}" --no-same-owner || exit 1
    : > "${HOME_DIR}/.runshore-seeded"
fi

trap stop_all TERM INT

echo "[INFO] Starting the global listener (port 7210)..."
"${LISTENER}" start || { echo "[FAIL] The global listener did not start."; exit 1; }

if [[ -e "${CREATED}" ]]; then
    echo "[INFO] Bringing the existing database ${DB} online..."
    dbm db_online
    is_online || { echo "[FAIL] ${DB} did not come ONLINE."; dbm db_state; exit 1; }
else
    create_database || exit 1
fi

echo "[PASS] ${DB} is ONLINE."

# MaxDB runs in the background, so this loop is the container's main process.
# The pod restarts only after four failed checks in a row.
failures=0
while true; do
    sleep "${CHECK_SECONDS}" & wait $!
    if is_online; then
        failures=0
    else
        failures=$((failures + 1))
        echo "[WARN] ${DB} is not ONLINE (check ${failures} of 4)."
        (( failures >= 4 )) && { echo "[FAIL] ${DB} stayed down; ending the container."; exit 1; }
    fi
done
