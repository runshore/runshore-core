#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../.." && pwd
)"

ENV_FILE="${ROOT_DIR}/shared/env/cloudwatch.env"

source "${ENV_FILE}"

validate_phase1() {

    echo
    echo "=================================================="
    echo " VALIDATE CLOUDWATCH PHASE 1"
    echo "=================================================="

    command -v aws >/dev/null

    echo "[OK] AWS CLI present"

}

validate_phase2() {

    echo
    echo "=================================================="
    echo " VALIDATE CLOUDWATCH PHASE 2"
    echo "=================================================="

    command -v aws >/dev/null

    echo "[OK] EC2 validation placeholder"

}

validate_phase3() {

    echo
    echo "=================================================="
    echo " VALIDATE CLOUDWATCH PHASE 3"
    echo "=================================================="

    command -v kubectl >/dev/null

    echo "[OK] kubectl present"

}

case "${1:-}" in

    phase1)
        validate_phase1
        ;;

    phase2)
        validate_phase2
        ;;

    phase3)
        validate_phase3
        ;;

    full)
        validate_phase1
        validate_phase2
        validate_phase3
        ;;

    *)
        echo "[ERROR] Invalid phase"
        exit 1
        ;;
esac

