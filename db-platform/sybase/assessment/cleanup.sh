#!/usr/bin/env bash

set -Eeuo pipefail

ACTION="${1:-reset}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"

BACKUP_DIR="${ROOT_DIR}/runtime/assessments/sybase/backups"
WAL_DIR="${ROOT_DIR}/runtime/assessments/sybase/wal"

echo
echo "=================================================="
echo " CLEANUP (${ACTION})"
echo "=================================================="
echo

case "${ACTION}" in

reset)

    rm -rf "${WAL_DIR}"
    mkdir -p "${WAL_DIR}"

    echo "Converging PostgreSQL runtime..."

    bash "${ROOT_DIR}/db-platform/sybase/bootstrap/docker/destroy.sh" || true
    bash "${ROOT_DIR}/db-platform/sybase/bootstrap/docker/deploy.sh"

    for i in {1..60}
    do
        if docker exec "${POSTGRES_CONTAINER}" \
            pg_isready \
            -U sybase >/dev/null 2>&1
        then
            echo "PostgreSQL ready"
            break
        fi

        sleep 2

        if [ "${i}" -eq 60 ]
        then
            echo "ERROR: PostgreSQL readiness timeout"
            docker logs "${POSTGRES_CONTAINER}" --tail 50 || true
            exit 1
        fi
    done

    docker exec "${POSTGRES_CONTAINER}" \
    psql \
    -U sybase \
    -d sybase \
    -c "DROP DATABASE IF EXISTS ${ASSESSMENT_DATABASE};" || true

    echo
    echo "Assessment state reset"
    echo
    ;;

rollback)

    if [ ! -f "${BACKUP_DIR}/full/sybase-full-backup.sql" ]
    then
        echo
        echo "ERROR: no backup available for rollback"
        echo
        exit 1
    fi

    bash "${ROOT_DIR}/db-platform/sybase/assessment/restore.sh"
    ;;

full)

    bash "${ROOT_DIR}/db-platform/sybase/bootstrap/docker/destroy.sh"
    ;;

destroy)

    bash "${ROOT_DIR}/db-platform/sybase/bootstrap/docker/destroy.sh"

    rm -rf "${BACKUP_DIR}"
    rm -rf "${WAL_DIR}"
    ;;

*)

    echo "Unsupported action: ${ACTION}"
    exit 1
    ;;

esac

echo
echo "=================================================="
echo " CLEANUP COMPLETE"
echo "=================================================="
echo
