#!/usr/bin/env bash
# Kubernetes probe: succeeds only when creation finished and MaxDB says ONLINE.
set -uo pipefail
[[ -e "${MAXDB_HOME:-/var/opt/sdb}/.runshore-database-created" ]] || exit 1
"${MAXDB_INSTALL_PATH:-/opt/sdb/MaxDB}/bin/dbmcli" \
    -d "${MAXDB_DATABASE:-DEMODB}" \
    -u "${MAXDB_DBM_USER},${MAXDB_DBM_PASSWORD}" db_state 2>/dev/null | grep -qw ONLINE
