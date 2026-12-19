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

SCOPE="${SCOPE:-unset}"   # runshore-containerd-no-docker: no silent default

case "${DATABASE}" in

    mongodb)
        case "${SCOPE}" in
            docker)
                echo "[ERROR] MongoDB workload scope 'docker' is not supported in the RunShore containerd edition (supported: kubernetes, aws, azure, gcp; Docker lives in runshore-v2)."
                exit 1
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
                echo "[ERROR] PostgreSQL workload scope 'docker' is not supported in the RunShore containerd edition (supported: kubernetes, aws, azure, gcp; Docker lives in runshore-v2)."
                exit 1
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
                echo "[ERROR] MySQL workload scope 'docker' is not supported in the RunShore containerd edition (supported: kubernetes, aws, azure, gcp; Docker lives in runshore-v2)."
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
