#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"

mkdir -p "${ASSESSMENT_RUNTIME_DIR}"

TMP_FILE="$(mktemp)"

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m shell \
-a '
su - sybase -c "
. ~/.sybase_env >/dev/null 2>&1

echo \"
set nocount on
go

select name
from master..sysdatabases
where name not in
(
 '\''master'\'',
 '\''model'\'',
 '\''tempdb'\'',
 '\''sybsystemdb'\'',
 '\''sybsystemprocs'\''
)
order by name
go
\" | isql \
-b \
-w180 \
-Usa \
-P{{ sybase_sa_password }} \
-SSYBASE_ASE01
"
' > "${TMP_FILE}"

DATABASES=()

while read -r LINE
do

    LINE="$(echo "${LINE}" | xargs)"

    [ -z "${LINE}" ] && continue

    if [[ "${LINE}" =~ ^[A-Za-z][A-Za-z0-9_]*$ ]]; then

        case "${LINE}" in
            name|SYBASE|ASE|OCS|REP|DSQUERY|DATABASE|PLATFORM|ENGINEERING)
                continue
                ;;
        esac

        DATABASES+=("${LINE}")

    fi

done < "${TMP_FILE}"

rm -f "${TMP_FILE}"

if [ "${#DATABASES[@]}" -eq 0 ]; then

    echo
    echo "=================================================="
    echo " NO USER DATABASES FOUND"
    echo "=================================================="
    echo

    exit 1

fi

echo
echo "=================================================="
echo " AVAILABLE DATABASES"
echo "=================================================="
echo

echo "0) Exit"

INDEX=1

for DB in "${DATABASES[@]}"
do
    echo "${INDEX}) ${DB}"
    INDEX=$((INDEX + 1))
done

echo
read -rp "Select database: " SELECTION

if ! [[ "${SELECTION}" =~ ^[0-9]+$ ]]; then

    echo
    echo "Invalid selection."
    echo

    exit 1

fi

if [ "${SELECTION}" -eq 0 ]; then

    echo
    echo "Exiting."
    echo

    exit 0

fi

MAX="${#DATABASES[@]}"

if [ "${SELECTION}" -gt "${MAX}" ]; then

    echo
    echo "Invalid selection."
    echo

    exit 1

fi

SELECTED_DATABASE="${DATABASES[$((SELECTION - 1))]}"

echo "${SELECTED_DATABASE}" \
> "${ASSESSMENT_RUNTIME_DIR}/selected_database"

echo
echo "=================================================="
echo " DATABASE SELECTED"
echo "=================================================="
echo "Database : ${SELECTED_DATABASE}"
echo
