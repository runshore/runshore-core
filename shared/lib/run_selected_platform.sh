#!/usr/bin/env bash

set -Eeuo pipefail

DATABASE="${1:?database required}"
MONITORING="${2:?monitoring required}"
ASSESSMENT="${3:?assessment required}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd
)"

source "${ROOT_DIR}/platform/lib/platform_runtime.sh"

ensure_platform_running "${DATABASE}"

echo
echo "=================================================="
echo " EXECUTION PLAN"
echo "=================================================="
echo

echo "Database   : ${DATABASE}"
echo "Monitoring : ${MONITORING}"
echo "Assessment : ${ASSESSMENT}"

case "${ASSESSMENT}" in

    customer-order-assessment)

        case "${DATABASE}" in

            mongodb)

                echo
                echo "[1/1] Customer Order PITR Assessment"
                echo

                bash \
                "${ROOT_DIR}/db-platform/mongodb/assessment/run_assessment.sh" \
                "${ROOT_DIR}/db-platform/common/assessments/customer-order-assessment"
                ;;

            postgres)

                echo
                echo "PostgreSQL PITR assessment pending"
                ;;

            mysql)

                echo
                echo "MySQL PITR assessment pending"
                ;;

            sybase)

                echo
                echo "Sybase PITR assessment pending"
                ;;

            *)

                echo
                echo "Unsupported database: ${DATABASE}"
                exit 1
                ;;

        esac
        ;;

    platform-deployment-assessment)

        echo
        echo "[1/1] Platform Deployment Assessment"
        echo

        bash \
        "${ROOT_DIR}/db-platform/common/assessments/platform-deployment-assessment/run.sh" \
        "${DATABASE}"
        ;;

    *)

        echo
        echo "Unsupported assessment: ${ASSESSMENT}"
        exit 1
        ;;

esac
