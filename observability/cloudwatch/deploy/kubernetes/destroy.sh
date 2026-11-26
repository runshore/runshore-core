#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../.." && pwd
)"

ENV_FILE="${ROOT_DIR}/shared/env/cloudwatch.env"
PLATFORM_LIB="${ROOT_DIR}/shared/lib/platform.sh"

source "${ENV_FILE}"
source "${PLATFORM_LIB}"


destroy_phase3() {

    echo
    echo "[INFO] Destroy CloudWatch Kubernetes integration"

}

destroy_phase2() {

    echo
    echo "[INFO] Destroy CloudWatch EC2 integration"

}

destroy_phase1() {

    echo
    echo "=================================================="
    echo " DESTROY CLOUDWATCH PHASE 1"
    echo " AWS FOUNDATION"
    echo "=================================================="

    validate_aws || return 0

    remove_log_group

}

case "${1:-}" in

    phase1)
        destroy_phase1
        ;;

    phase2)
        destroy_phase2
        ;;

    phase3)
        destroy_phase3
        ;;

    full)
        destroy_phase3
        destroy_phase2
        destroy_phase1
        ;;

    *)
        echo "[ERROR] Invalid phase"
        exit 1
        ;;
esac

