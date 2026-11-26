#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

DATABASE="${1:-}"

if [[ -z "${DATABASE}" ]]; then
    echo "[ERROR] Usage: tools/check_workload.sh <database>"
    exit 1
fi

DATABASE="$(
    printf '%s' "${DATABASE}" |
    tr '[:upper:]' '[:lower:]'
)"

SCOPE="$(
    jq -r '.provider // .scope // empty' \
        "${ROOT_DIR}/runtime/state/scope.json"
)"

SCOPE="${SCOPE:-docker}"

case "${DATABASE}" in

    mongodb)
        case "${SCOPE}" in
            docker)
                exec "${ROOT_DIR}/db-platform/mongodb/workload/docker/evidence.sh"
                ;;
            kubernetes)
                if [[ -x "${ROOT_DIR}/db-platform/mongodb/workload/kubernetes/evidence.sh" ]]; then
                    exec "${ROOT_DIR}/db-platform/mongodb/workload/kubernetes/evidence.sh"
                fi

                echo "[ERROR] MongoDB Kubernetes workload evidence is not implemented."
                exit 1
                ;;
            *)
                echo "[ERROR] Unsupported MongoDB workload scope: ${SCOPE}"
                exit 1
                ;;
        esac
        ;;

    postgres|postgresql)
        case "${SCOPE}" in
            docker)
                exec "${ROOT_DIR}/db-platform/postgres/workload/docker/evidence.sh"
                ;;
            kubernetes)
                if [[ -x "${ROOT_DIR}/db-platform/postgres/workload/kubernetes/evidence.sh" ]]; then
                    exec "${ROOT_DIR}/db-platform/postgres/workload/kubernetes/evidence.sh"
                fi

                echo "[ERROR] PostgreSQL Kubernetes workload evidence is not implemented."
                exit 1
                ;;
            *)
                echo "[ERROR] Unsupported PostgreSQL workload scope: ${SCOPE}"
                exit 1
                ;;
        esac
        ;;

    mysql)
        case "${SCOPE}" in
            docker)
                if [[ -x "${ROOT_DIR}/db-platform/mysql/workload/docker/evidence.sh" ]]; then
                    exec "${ROOT_DIR}/db-platform/mysql/workload/docker/evidence.sh"
                fi

                echo "[ERROR] MySQL Docker workload evidence is not implemented."
                exit 1
                ;;
            kubernetes)
                if [[ -x "${ROOT_DIR}/db-platform/mysql/workload/kubernetes/evidence.sh" ]]; then
                    exec "${ROOT_DIR}/db-platform/mysql/workload/kubernetes/evidence.sh"
                fi

                echo "[ERROR] MySQL Kubernetes workload evidence is not implemented."
                exit 1
                ;;
            *)
                echo "[ERROR] Unsupported MySQL workload scope: ${SCOPE}"
                exit 1
                ;;
        esac
        ;;

    sybase)
        echo "[ERROR] Sybase workload evidence is not implemented."
        exit 1
        ;;

    *)
        echo "[ERROR] Unsupported database: ${DATABASE}"
        exit 1
        ;;
esac
