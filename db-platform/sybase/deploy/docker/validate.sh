#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# CONFIGURATION
###############################################################################

CONTAINER_NAME="sybase-assessment"

# ASE sa login: from the environment when set, otherwise the password the image was
# built with (db-platform/sybase/common/ase_image_password.sh). No password is written here.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../common" && pwd)/ase_image_password.sh"
SYBASE_PASSWORD="${SYBASE_PASSWORD:-${SYBASE_SA_PASSWORD:-$(dbplat_ase_image_password || true)}}"
if [[ -z "${SYBASE_PASSWORD}" ]]
then
    echo "[FAIL] No ASE password: set it in the environment, or check SY_CFG_ASE_PASSWORD in" >&2
    echo "       db-platform/sybase/image/response-file.txt." >&2
    exit 1
fi

echo
echo "=================================================="
echo " VALIDATING ASE"
echo "=================================================="
echo

###############################################################################
# CONTAINER EXISTS
###############################################################################

if ! docker ps --format '{{.Names}}' | grep -qx "${CONTAINER_NAME}"
then
    echo "STATUS: OFFLINE"
    exit 1
fi

###############################################################################
# CREATE VALIDATION SQL
###############################################################################

docker exec "${CONTAINER_NAME}" bash -c '
cat >/tmp/validate.sql <<SQL
select @@version
go
SQL

chown sybase:sybase /tmp/validate.sql
'

###############################################################################
# EXECUTE VALIDATION
###############################################################################

# dbplat-ase-stdin-login: the password goes to the container on stdin, then to su on stdin.
if printf '%s\n' "${SYBASE_PASSWORD}" | docker exec -i "${CONTAINER_NAME}" bash -c '
IFS= read -r ase_pw
printf "%s\n" "${ase_pw}" | su - sybase -c "
IFS= read -r ase_pw
source /opt/sap/SYBASE.sh >/dev/null 2>&1

isql \
-b \
-Usa \
-P\"\${ase_pw}\" \
-SSYBASE \
-i /tmp/validate.sql >/dev/null 2>&1
"
'
then
    echo "STATUS: HEALTHY"
    exit 0
fi

###############################################################################
# NOT READY
###############################################################################

echo "STATUS: STARTING_UP"
exit 1
