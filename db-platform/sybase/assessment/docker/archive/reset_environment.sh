#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

CONTAINER_NAME="sybase-assessment"

echo
echo "=================================================="
echo " SYBASE ASSESSMENT RESET"
echo "=================================================="
echo

###############################################################################
# DESTROY / DEPLOY
###############################################################################

echo
echo "Destroying Sybase container..."
echo

bash "${ROOT_DIR}/db-platform/sybase/deploy/docker/destroy.sh"

echo
echo "Deploying fresh Sybase container..."
echo

bash -x  "${ROOT_DIR}/db-platform/sybase/deploy/docker/deploy.sh"

###############################################################################
# WAIT FOR ASE
###############################################################################

echo
echo "=================================================="
echo " VALIDATING ASE"
echo "=================================================="
echo

READY=0

for i in $(seq 1 60)
do
    if docker exec "${CONTAINER_NAME}" bash -c '
        su - sybase -c "
        source /opt/sap/SYBASE.sh >/dev/null 2>&1

        isql -Usa -PSybase123 -SSYBASE <<SQL >/dev/null 2>&1
select 1
go
SQL
        "
    '
    then
        READY=1
        break
    fi

    sleep 2
done

if [ "${READY}" -ne 1 ]
then
    echo
    echo "[CRITICAL] ASE not available after deployment."
    exit 1
fi

###############################################################################
# INITIALISE STORAGE DEVICES
###############################################################################

echo
echo "=================================================="
echo " INITIALISING STORAGE DEVICES"
echo "=================================================="
echo

docker exec "${CONTAINER_NAME}" bash -c '
mkdir -p \
    /sybase/data \
    /sybase/log \
    /sybase/temp \
    /sybase/backups

chmod 777 \
    /sybase/data \
    /sybase/log \
    /sybase/temp \
    /sybase/backups

ls -ld \
    /sybase \
    /sybase/data \
    /sybase/log \
    /sybase/temp \
    /sybase/backups
'

docker cp \
"${ROOT_DIR}/db-platform/sybase/deploy/docker/device_init.sql" \
"${CONTAINER_NAME}:/tmp/device_init.sql"

docker exec "${CONTAINER_NAME}" bash -c '
chown sybase:sybase /tmp/device_init.sql

su - sybase -c "
source /opt/sap/SYBASE.sh >/dev/null 2>&1

isql \
-b \
-Usa \
-PSybase123 \
-SSYBASE \
-i /tmp/device_init.sql
"
'

echo
echo "[SUCCESS] Storage devices initialised."
echo

###############################################################################
# RESET ASSESSMENT DATABASE
###############################################################################

echo
echo "=================================================="
echo " RESET ASSESSMENT DATABASE"
echo "=================================================="
echo

###############################################################################
# RESET ASSESSMENT DATABASE
###############################################################################

echo
echo "=================================================="
echo " RESET ASSESSMENT DATABASE"
echo "=================================================="
echo

docker exec "${CONTAINER_NAME}" bash -c "cat > /tmp/reset_assessmentdb.sql <<'SQL'
use master
go

if exists
(
    select 1
    from master..sysdatabases
    where name = 'assessmentdb'
)
begin
    checkpoint
    drop database assessmentdb
end
go

create database assessmentdb
on datadev = '150M'
log on logdev = '100M'
go

select name
from master..sysdatabases
where name = 'assessmentdb'
go

use assessmentdb
go

select db_name()
go
SQL"

docker exec "${CONTAINER_NAME}" bash -c '
su - sybase -c "
source /opt/sap/SYBASE.sh >/dev/null 2>&1

isql -Usa -PSybase123 -SSYBASE -b -i /tmp/reset_assessmentdb.sql
"
'

###############################################################################
# VALIDATE DATABASE
###############################################################################

echo
echo "=================================================="
echo " VALIDATE ASSESSMENT DATABASE"
echo "=================================================="
echo

docker exec "${CONTAINER_NAME}" bash -c "cat > /tmp/validate_assessmentdb.sql <<'SQL'
use assessmentdb
go

select 'ASSESSMENTDB_READY' as status
go

select count(*)
from sysobjects
where type = 'U'
go
SQL"

docker exec "${CONTAINER_NAME}" bash -c '
su - sybase -c "
source /opt/sap/SYBASE.sh >/dev/null 2>&1

isql -Usa -PSybase123 -SSYBASE -b -i /tmp/validate_assessmentdb.sql
"
'

echo
echo "=================================================="
echo " RESET COMPLETE"
echo "=================================================="
echo

exit 0
