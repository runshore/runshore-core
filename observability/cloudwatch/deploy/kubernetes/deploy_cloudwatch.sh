#!/usr/bin/env bash 

set -euo pipefail

SCRIPT_DIR="$( cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ROOT_DIR="$( cd "${SCRIPT_DIR}/../../.." && pwd)"

ENV_FILE="${ROOT_DIR}/shared/env/cloudwatch.env"
PLATFORM_LIB="${ROOT_DIR}/shared/lib/platform.sh"

source "${ENV_FILE}"
source "${PLATFORM_LIB}"

LOG_DIR="${ROOT_DIR}/observability/cloudwatch/evidence/runtime"

mkdir -p "${LOG_DIR}"
ls -l ${LOG_DIR}

LOG_FILE="${LOG_DIR}/deploy_cloudwatch.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo "[DEBUG] tee enabled"


deploy_phase1() {

    echo
    echo "=================================================="
    echo " CLOUDWATCH PHASE 1"
    echo " AWS FOUNDATION"
    echo "=================================================="

    validate_aws || return 0

    ensure_log_group

    ensure_log_retention

    echo
    echo "[INFO] AWS Region: ${AWS_REGION}"
    echo "[INFO] Log Group : ${CLOUDWATCH_LOG_GROUP}"

}

deploy_phase2() {

    echo
    echo "=================================================="
    echo " CLOUDWATCH PHASE 2"
    echo " EC2 AGENT"
    echo "=================================================="

    echo "[INFO] CloudWatch Agent deployment placeholder"

}

deploy_phase3() {

    echo
    echo "=================================================="
    echo " CLOUDWATCH PHASE 3"
    echo " KUBERNETES AGENT"
    echo "=================================================="

    echo "[INFO] CloudWatch DaemonSet deployment placeholder"

}

case "${1:-}" in

    phase1)

        echo
        echo "[PHASE 1] AWS Foundation"

        deploy_phase1
        ;;

    phase2)

        echo
        echo "[PHASE 2] EC2 CloudWatch Agent"

        deploy_phase1
        deploy_phase2
        ;;

    phase3)

        echo
        echo "[PHASE 3] Kubernetes CloudWatch"

        deploy_phase1
        deploy_phase2
        deploy_phase3
        ;;

    full)

        echo
        echo "[FULL] CloudWatch Deployment"

        deploy_phase1
        deploy_phase2
        deploy_phase3
        ;;

    *)

        echo
        echo "Usage:"
        echo
        echo "  $0 phase1"
        echo "  $0 phase2"
        echo "  $0 phase3"
        echo "  $0 full"
        echo

        exit 1
        ;;
esac
