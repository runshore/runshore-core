#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"

# Resolve the selected deployment scope from the canonical scope
# configuration. The caller/orchestrator supplies SCOPE for cloud
# deployments; local/manual execution remains supported.
source "${ROOT_DIR}/shared/env/resolve_scope.sh"

echo
echo "=================================================="
echo " MONGODB PLATFORM DEPLOYMENT"
echo " SCOPE=${SCOPE}  PLATFORM_TYPE=${PLATFORM_TYPE}  KUBE_CONTEXT=${KUBE_CONTEXT:-<ambient>}"
echo "=================================================="

case "${PLATFORM_TYPE}" in
    eks|kubeadm|aks|gke)

        echo
        echo "[STEP 1] Provision backup storage / credentials"

        case "${SCOPE}" in
            aws)
                echo "[INFO] Provider: aws"
                echo "[INFO] Provisioning AWS S3 backup credentials"

                bash "${ROOT_DIR}/platform/cloud/shared/setup_mongodb_backup_creds.sh"
                ;;
            *)
                echo "[INFO] Provider: ${SCOPE}"
                echo "[INFO] Provider: ${SCOPE} -- backup storage configuration handled by deploy_cluster.sh"
                ;;
        esac

        echo
        echo "[STEP 2] Deploy MongoDB operator"

        bash "${SCRIPT_DIR}/deploy_operator.sh"

        echo
        echo "[STEP 3] Deploy MongoDB cluster"

        bash "${SCRIPT_DIR}/deploy_cluster.sh"
        ;;

    docker)
        echo "[ERROR] MongoDB kubernetes deploy invoked with PLATFORM_TYPE=docker."
        echo "        This script is for kubernetes-family scopes only --"
        echo "        docker scope should use the docker-compose deploy path instead."
        exit 1
        ;;

    *)
        echo "[ERROR] Unsupported PLATFORM_TYPE=${PLATFORM_TYPE}"
        exit 1
        ;;
esac
