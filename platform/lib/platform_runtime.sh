#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd
)"

platform_exists() {

    local PLATFORM="${1:?platform required}"

    case "${PLATFORM}" in

        postgres)

            docker ps \
            --filter name=postgres-assessment \
            --filter status=running \
            --format '{{.Names}}' \
            | grep -q '^postgres-assessment$'
            ;;

        mysql)

            docker ps \
            --filter name=mysql-assessment \
            --filter status=running \
            --format '{{.Names}}' \
            | grep -q '^mysql-assessment$'
            ;;

        mongodb)

            docker ps \
            --filter name=mongodb-assessment \
            --filter status=running \
            --format '{{.Names}}' \
            | grep -q '^mongodb-assessment$'
            ;;

        *)

            echo "Unsupported platform: ${PLATFORM}"
            exit 1
            ;;

    esac

}

platform_deploy() {

    local PLATFORM="${1:?platform required}"

    case "${PLATFORM}" in

        postgres)

            bash "${ROOT_DIR}/db-platform/postgres/deploy/docker/deploy.sh"
            ;;

        mysql)

            bash "${ROOT_DIR}/db-platform/mysql/deploy/docker/deploy.sh"
            ;;

        mongodb)

            bash "${ROOT_DIR}/db-platform/mongodb/deploy/docker/deploy.sh"
            ;;

        *)

            echo "Unsupported platform: ${PLATFORM}"
            exit 1
            ;;

    esac

}

platform_wait() {

    local PLATFORM="${1:?platform required}"

    case "${PLATFORM}" in

        postgres)

            until docker exec postgres-assessment \
            pg_isready \
            -U postgres >/dev/null 2>&1
            do
                sleep 2
            done
            ;;

        mysql)

            until docker exec mysql-assessment \
            mysqladmin ping \
            -h localhost \
            -uroot \
            -pmysql \
            --silent >/dev/null 2>&1
            do
                sleep 2
            done
            ;;

        mongodb)

            until docker exec mongodb-assessment \
            mongosh --quiet --eval '
            try {
                quit(rs.status().myState == 1 ? 0 : 1)
            } catch (e) {
                quit(1)
            }
            ' >/dev/null 2>&1
            do
                sleep 2
            done
            ;;

    esac

}

ensure_platform_running() {

    local PLATFORM="${1:?platform required}"

    echo
    echo "=================================================="
    echo " PLATFORM CONVERGENCE"
    echo "=================================================="
    echo
    echo "Platform : ${PLATFORM}"
    echo

    if ! platform_exists "${PLATFORM}"
    then

        echo "Status   : NOT RUNNING"
        echo "Action   : DEPLOY"
        echo

        platform_deploy "${PLATFORM}"

    else

        echo "Status   : RUNNING"

    fi

    echo
    echo "Action   : WAIT"
    echo

    platform_wait "${PLATFORM}"

    echo "Status   : READY"
    echo

}

    if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
    then

        echo
        echo "=================================================="
        echo " PLATFORM RUNTIME LIBRARY"
        echo "=================================================="
        echo
        echo "This file contains function definitions."
        echo
        echo "Usage:"
        echo
        echo "source platform/lib/platform_runtime.sh"
        echo
        echo "ensure_platform_running postgres"
        echo "ensure_platform_running mysql"
        echo "ensure_platform_running mongodb"
        echo
        exit 0
    fi
