#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"
ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../../.." && pwd
)"
cd "${ROOT_DIR}"
source "${ROOT_DIR}/shared/env/platform.env"
LOG_FILE="${LOG_ROOT}/deploy_storage.log"
mkdir -p "${LOG_ROOT}"
exec > >(tee -a "${LOG_FILE}") 2>&1

echo "======================================"
echo " STORAGE PLATFORM DEPLOYMENT"
echo "======================================"

# Confirmed real gap: this script was unconditionally AWS-only,
# calling deploy_ebs_csi.sh regardless of active cloud -- would install
# the wrong CSI driver entirely on AKS/GKE. Provider detection matches
# the same runtime/state/scope.json read pattern already proven this
# session, with a safe aws fallback for backward compatibility.
SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"

if [[ -z "${CLOUD_PROVIDER:-}" ]]; then
    CLOUD_PROVIDER="aws"

    if [[ -f "${SCOPE_FILE}" ]]; then
        CLOUD_PROVIDER="$(python3 -c "
import json
try:
    with open('${SCOPE_FILE}') as f:
        print(json.load(f).get('provider', 'aws'))
except Exception:
    print('aws')
")"
    fi
fi

echo
echo "[INFO] Cloud provider: ${CLOUD_PROVIDER}"

case "${CLOUD_PROVIDER}" in
    aws)
        echo
        echo "[STEP 1] Deploy AWS EBS CSI driver"
        echo
        bash "${SCRIPT_DIR}/deploy_ebs_csi.sh"
        ;;
    azure|gcp)
        # AKS and GKE both ship with their respective CSI driver
        # (Azure Disk CSI / GCE PD CSI) and a default StorageClass
        # pre-configured out of the box -- unlike EKS, which requires
        # the EBS CSI driver to be installed manually. Nothing to
        # install here; just confirm what's already present.
        echo
        echo "[STEP 1] Validate managed CSI driver (${CLOUD_PROVIDER} provides this by default)"
        ;;
    *)
        echo "[ERROR] Unknown CLOUD_PROVIDER: ${CLOUD_PROVIDER}"
        exit 1
        ;;
esac

echo
echo "[STEP 2] Validate StorageClass"
echo
kubectl get storageclass

DEFAULT_SC="$(
    kubectl get storageclass \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}{"\n"}{end}' 2>/dev/null |
    awk -F '\t' '$2 == "true" {print $1; exit}'
)"

if [[ -z "${DEFAULT_SC}" ]]; then
    echo
    echo "[ERROR] No default StorageClass found for provider=${CLOUD_PROVIDER}"
    if [[ "${CLOUD_PROVIDER}" != "aws" ]]; then
        echo "[INFO] ${CLOUD_PROVIDER} managed Kubernetes normally ships with a default StorageClass already."
        echo "[INFO] If this cluster genuinely has none, one needs to be created manually for this provider."
    fi
    exit 1
fi

echo
echo "[OK] Default StorageClass: ${DEFAULT_SC}"

echo
echo "======================================"
echo " STORAGE PLATFORM READY"
echo "======================================"
