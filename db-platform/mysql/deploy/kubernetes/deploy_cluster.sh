#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/mysql.env"

NAMESPACE="${MYSQL_NAMESPACE}"
MANIFEST_DIR="${ROOT_DIR}/db-platform/mysql/manifests"
TEMPLATE="${MANIFEST_DIR}/pxc-cluster.yaml.tpl"
MANIFEST="${ROOT_DIR}/runtime/rendered/mysql/pxc-cluster.yaml"   # dbplat-rendered-manifests: never over the tracked file
mkdir -p "$(dirname "${MANIFEST}")"

SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"
MYSQL_SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mysql_secrets.env"

if command -v gtimeout >/dev/null 2>&1; then
    TIMEOUT_CMD="gtimeout"
elif command -v timeout >/dev/null 2>&1; then
    TIMEOUT_CMD="timeout"
else
    echo "[ERROR] Neither timeout nor gtimeout found"
    echo "[INFO] Install coreutils: brew install coreutils"
    exit 1
fi

echo
echo "=========================================="
echo " DEPLOY PXC CLUSTER"
echo "=========================================="

###############################################################################
# Provider resolution
###############################################################################

read_active_provider() {

    # Explicit provider supplied by the orchestrator takes precedence.
    # This is required for provider-specific orchestrators such as:
    #   platform/cloud/gcp/orchestrator/deploy.sh
    #
    # Local/manual execution continues to use runtime/state/scope.json.
    if [[ -n "${CLOUD_PROVIDER:-}" ]]; then

        case "${CLOUD_PROVIDER}" in
            docker|kubernetes)
                echo "local"
                return
                ;;

            aws|azure|gcp)
                echo "${CLOUD_PROVIDER}"
                return
                ;;

            *)
                echo "[ERROR] Unsupported CLOUD_PROVIDER: ${CLOUD_PROVIDER}" >&2
                return 1
                ;;
        esac
    fi

    if [[ ! -f "${SCOPE_FILE}" ]]; then
        echo "local"
        return
    fi

    python3 - "${SCOPE_FILE}" <<'PY'
import json
import sys

try:
    with open(sys.argv[1]) as f:
        data = json.load(f)

    provider = data.get("provider", "local")

    if provider in {"docker", "kubernetes"}:
        print("local")
    elif provider in {"aws", "azure", "gcp"}:
        print(provider)
    else:
        print("local")
except Exception:
    print("local")
PY
}

CLOUD_PROVIDER="$(read_active_provider)"

echo
echo "[INFO] Provider: ${CLOUD_PROVIDER}"

###############################################################################
# Storage configuration
###############################################################################

BACKUP_STORAGE_NAME=""
BACKUP_STORAGE_SPEC=""

configure_local_storage() {

    echo "[INFO] Backup provider: local / MinIO"

    bash "${ROOT_DIR}/db-platform/mysql/backup/minio/kubernetes/deploy_minio.sh"

    BACKUP_STORAGE_NAME="minio-backup"

    BACKUP_STORAGE_SPEC="$(cat <<EOF2
      minio-backup:
        type: s3
        resources:
          requests:
            memory: "1Gi"
            cpu: "500m"
          limits:
            memory: "2Gi"
            cpu: "1"
        s3:
          bucket: mysql-backups
          credentialsSecret: mysql-backup-minio-creds
          region: eu-west-2
          endpointUrl: http://minio.${NAMESPACE}.svc.cluster.local:9000
EOF2
)"
}

configure_aws_storage() {

    echo "[INFO] Backup provider: AWS S3"


    if [[ ! -f "${MYSQL_SECRETS_ENV}" ]]; then
        echo "[ERROR] ${MYSQL_SECRETS_ENV} not found."
        exit 1
    fi

    BACKUP_BUCKET="$(
        grep '^MYSQL_BACKUP_BUCKET=' "${MYSQL_SECRETS_ENV}" |
        cut -d= -f2-
    )"

    ACCESS_KEY="$(
        grep '^AWS_ACCESS_KEY_ID=' "${MYSQL_SECRETS_ENV}" |
        cut -d= -f2-
    )"

    SECRET_KEY="$(
        grep '^AWS_SECRET_ACCESS_KEY=' "${MYSQL_SECRETS_ENV}" |
        cut -d= -f2-
    )"

    [[ -n "${BACKUP_BUCKET}" ]] || {
        echo "[ERROR] MYSQL_BACKUP_BUCKET is not configured."
        exit 1
    }

    [[ -n "${ACCESS_KEY}" ]] || {
        echo "[ERROR] AWS_ACCESS_KEY_ID is not configured."
        exit 1
    }

    [[ -n "${SECRET_KEY}" ]] || {
        echo "[ERROR] AWS_SECRET_ACCESS_KEY is not configured."
        exit 1
    }

    CREDENTIALS_SECRET="mysql-backup-s3-creds"

    kubectl create secret generic "${CREDENTIALS_SECRET}" \
        --namespace "${NAMESPACE}" \
        --from-literal=AWS_ACCESS_KEY_ID="${ACCESS_KEY}" \
        --from-literal=AWS_SECRET_ACCESS_KEY="${SECRET_KEY}" \
        --dry-run=client \
        -o yaml |
        kubectl apply -f -

    BUCKET_REGION="$(bash "${ROOT_DIR}/platform/lib/s3_bucket_region.sh" "${BACKUP_BUCKET}")"
    BACKUP_STORAGE_NAME="s3-backup"

    BACKUP_STORAGE_SPEC="$(cat <<EOF2
      s3-backup:
        type: s3
        resources:
          requests:
            memory: "1Gi"
            cpu: "500m"
          limits:
            memory: "2Gi"
            cpu: "1"
        s3:
          bucket: ${BACKUP_BUCKET}
          credentialsSecret: ${CREDENTIALS_SECRET}
          region: ${BUCKET_REGION}
EOF2
)"
}

configure_gcp_storage() {

    echo "[INFO] Backup provider: GCP Cloud Storage"

    GCP_SETUP="${ROOT_DIR}/db-platform/mysql/deploy/kubernetes/setup_gcp_backup.sh"

    if [[ ! -x "${GCP_SETUP}" ]]; then
        echo "[ERROR] GCP MySQL backup setup script is missing:"
        echo "        ${GCP_SETUP}"
        exit 1
    fi

    bash "${GCP_SETUP}"

    if [[ ! -f "${MYSQL_SECRETS_ENV}" ]]; then
        echo "[ERROR] ${MYSQL_SECRETS_ENV} not found after GCP setup."
        exit 1
    fi

    BACKUP_BUCKET="$(
        grep '^MYSQL_GCP_BACKUP_BUCKET=' "${MYSQL_SECRETS_ENV}" |
        cut -d= -f2-
    )"

    HMAC_ACCESS_ID="$(
        grep '^MYSQL_GCP_HMAC_ACCESS_ID=' "${MYSQL_SECRETS_ENV}" |
        cut -d= -f2-
    )"

    HMAC_SECRET="$(
        grep '^MYSQL_GCP_HMAC_SECRET=' "${MYSQL_SECRETS_ENV}" |
        cut -d= -f2-
    )"

    [[ -n "${BACKUP_BUCKET}" ]] || {
        echo "[ERROR] MYSQL_GCP_BACKUP_BUCKET is not configured."
        exit 1
    }

    [[ -n "${HMAC_ACCESS_ID}" ]] || {
        echo "[ERROR] MYSQL_GCP_HMAC_ACCESS_ID is not configured."
        exit 1
    }

    [[ -n "${HMAC_SECRET}" ]] || {
        echo "[ERROR] MYSQL_GCP_HMAC_SECRET is not configured."
        exit 1
    }

    CREDENTIALS_SECRET="mysql-backup-gcp-creds"

    kubectl create secret generic "${CREDENTIALS_SECRET}" \
        --namespace "${NAMESPACE}" \
        --from-literal=AWS_ACCESS_KEY_ID="${HMAC_ACCESS_ID}" \
        --from-literal=AWS_SECRET_ACCESS_KEY="${HMAC_SECRET}" \
        --dry-run=client \
        -o yaml |
        kubectl apply -f -

    BACKUP_STORAGE_NAME="gcp-backup"

    BACKUP_STORAGE_SPEC="$(cat <<EOF2
      gcp-backup:
        type: s3
        resources:
          requests:
            memory: "1Gi"
            cpu: "500m"
          limits:
            memory: "2Gi"
            cpu: "1"
        s3:
          bucket: ${BACKUP_BUCKET}
          credentialsSecret: ${CREDENTIALS_SECRET}
          region: us-central1
          endpointUrl: https://storage.googleapis.com
EOF2
)"

    echo "[OK] GCS bucket: ${BACKUP_BUCKET}"
    echo "[OK] GCS endpoint: https://storage.googleapis.com"
    echo "[OK] PXC storage type: s3-compatible"
}

configure_azure_storage() {

    echo "[INFO] Backup provider: Azure Blob Storage"

    AZURE_SETUP="${ROOT_DIR}/db-platform/mysql/deploy/kubernetes/setup_azure_backup.sh"

    if [[ ! -x "${AZURE_SETUP}" ]]; then
        echo "[ERROR] Azure MySQL backup setup script is missing:"
        echo "        ${AZURE_SETUP}"
        echo
        echo "[ERROR] Refusing to silently fall back to MinIO."
        exit 1
    fi

    bash "${AZURE_SETUP}"

    if [[ ! -f "${MYSQL_SECRETS_ENV}" ]]; then
        echo "[ERROR] ${MYSQL_SECRETS_ENV} not found after Azure setup."
        exit 1
    fi

    AZURE_CONTAINER="$(
        grep '^MYSQL_AZURE_CONTAINER=' "${MYSQL_SECRETS_ENV}" |
        cut -d= -f2-
    )"

    AZURE_ACCOUNT="$(
        grep '^MYSQL_AZURE_STORAGE_ACCOUNT=' "${MYSQL_SECRETS_ENV}" |
        cut -d= -f2-
    )"

    AZURE_KEY="$(
        grep '^MYSQL_AZURE_STORAGE_KEY=' "${MYSQL_SECRETS_ENV}" |
        cut -d= -f2-
    )"

    [[ -n "${AZURE_CONTAINER}" ]] || {
        echo "[ERROR] MYSQL_AZURE_CONTAINER is not configured."
        exit 1
    }

    [[ -n "${AZURE_ACCOUNT}" ]] || {
        echo "[ERROR] MYSQL_AZURE_STORAGE_ACCOUNT is not configured."
        exit 1
    }

    [[ -n "${AZURE_KEY}" ]] || {
        echo "[ERROR] MYSQL_AZURE_STORAGE_KEY is not configured."
        exit 1
    }

    CREDENTIALS_SECRET="mysql-backup-azure-creds"

    kubectl create secret generic "${CREDENTIALS_SECRET}" \
        --namespace "${NAMESPACE}" \
        --from-literal=AZURE_STORAGE_ACCOUNT_NAME="${AZURE_ACCOUNT}" \
        --from-literal=AZURE_STORAGE_ACCOUNT_KEY="${AZURE_KEY}" \
        --dry-run=client \
        -o yaml |
        kubectl apply -f -

    BACKUP_STORAGE_NAME="azure-backup"

    BACKUP_STORAGE_SPEC="$(cat <<EOF2
      azure-backup:
        type: azure
        resources:
          requests:
            memory: "1Gi"
            cpu: "500m"
          limits:
            memory: "2Gi"
            cpu: "1"
        azure:
          container: ${AZURE_CONTAINER}
          credentialsSecret: ${CREDENTIALS_SECRET}
          endpointUrl: https://${AZURE_ACCOUNT}.blob.core.windows.net
EOF2
)"

    echo "[OK] Azure Blob container: ${AZURE_CONTAINER}"
}

case "${CLOUD_PROVIDER}" in
    local)
        configure_local_storage
        ;;
    aws)
        configure_aws_storage
        ;;
    gcp)
        configure_gcp_storage
        ;;
    azure)
        configure_azure_storage
        ;;
    *)
        echo "[ERROR] Unsupported provider: ${CLOUD_PROVIDER}"
        exit 1
        ;;
esac

###############################################################################
# Render manifest
###############################################################################

# dbplat-pxc-crversion: crVersion must equal the running operator's version.
# On a mismatch the nodes get the other version's helper scripts, whose crash
# report the operator cannot read -- it then never recovers a full-cluster crash.
_pxc_op_ver="$(kubectl get deployment pxc-operator -n "${MYSQL_NAMESPACE:-mysql}" \
    -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null | sed -n 's/.*:\([0-9][0-9.]*\)$/\1/p' || true)"
if [[ -n "${_pxc_op_ver}" && "${_pxc_op_ver}" != "${PXC_OPERATOR_VERSION}" ]]; then
    echo "[INFO] crVersion ${PXC_OPERATOR_VERSION} -> ${_pxc_op_ver} (the running operator's version; they must match)"
    PXC_OPERATOR_VERSION="${_pxc_op_ver}"
fi

echo
echo "[STEP] Render PXC manifest"

python3 - \
    "${TEMPLATE}" \
    "${MANIFEST}" \
    "${BACKUP_STORAGE_NAME}" \
    "${BACKUP_STORAGE_SPEC}" \
    "${PXC_CLUSTER_NAME}" \
    "${MYSQL_NAMESPACE}" \
    "${PXC_OPERATOR_VERSION}" \
    "${PMM_SERVER_HOST}" \
    "${PMM_CLIENT_IMAGE}" \
    "${PXC_SIZE}" \
    "${PXC_IMAGE}" \
    "${PXC_STORAGE}" \
    "${HAPROXY_SIZE}" <<'PY'
from pathlib import Path
import sys

(
    template_path,
    manifest_path,
    storage_name,
    storage_spec,
    cluster_name,
    namespace,
    operator_version,
    pmm_server,
    pmm_image,
    pxc_size,
    pxc_image,
    pxc_storage,
    haproxy_size,
) = sys.argv[1:]

text = Path(template_path).read_text()

replacements = {
    "__BACKUP_STORAGE_NAME__": storage_name,
    "__BACKUP_STORAGE_SPEC__": storage_spec,
    "__PXC_CLUSTER_NAME__": cluster_name,
    "__MYSQL_NAMESPACE__": namespace,
    "__PXC_OPERATOR_VERSION__": operator_version,
    "__PMM_SERVER_HOST__": pmm_server,
    "__PMM_CLIENT_IMAGE__": pmm_image,
    "__PXC_SIZE__": pxc_size,
    "__PXC_IMAGE__": pxc_image,
    "__PXC_STORAGE__": pxc_storage,
    "__HAPROXY_SIZE__": haproxy_size,
}

for key, value in replacements.items():
    text = text.replace(key, value)

remaining = [
    token for token in replacements
    if token in text
]

if remaining:
    raise SystemExit(
        "Unresolved template variables: " + ", ".join(remaining)
    )

Path(manifest_path).write_text(text)
PY

echo "[OK] Manifest rendered:"
echo "     storageName=${BACKUP_STORAGE_NAME}"

###############################################################################
# Apply
###############################################################################

echo
echo "[STEP] Apply PXC manifest"

APPLY_OK=false

for i in $(seq 1 12); do

    if kubectl apply \
        --server-side \
        -f "${MANIFEST}" \
        2>/tmp/pxc_apply_err
    then
        APPLY_OK=true
        break
    fi

    if grep -q "connection refused\|dial tcp" /tmp/pxc_apply_err
    then
        echo "[INFO] Operator webhook not ready yet, retrying (${i}/12)..."
        sleep 5
    else
        echo "[ERROR] Manifest apply failed:"
        cat /tmp/pxc_apply_err
        exit 1
    fi
done

if [[ "${APPLY_OK}" != "true" ]]
then
    echo "[ERROR] Manifest apply still failing after 60s"
    cat /tmp/pxc_apply_err
    exit 1
fi

rm -f /tmp/pxc_apply_err

###############################################################################
# Wait for cluster
###############################################################################

echo
echo "[STEP] Wait for PXC CR"

"${TIMEOUT_CMD}" 300 bash -c "
until kubectl get pxc ${PXC_CLUSTER_NAME} -n ${NAMESPACE} >/dev/null 2>&1
do
    echo '[INFO] Waiting for PXC CR creation...'
    sleep 5
done
"

echo
echo "[STEP] Wait for StatefulSet creation"

"${TIMEOUT_CMD}" 300 bash -c "
until kubectl get sts -n ${NAMESPACE} --no-headers 2>/dev/null | grep -q pxc
do
    echo '[INFO] Waiting for StatefulSet creation...'
    sleep 5
done
"

echo
echo "[STEP] Wait for PXC pod creation"

"${TIMEOUT_CMD}" 300 bash -c "
until kubectl get pods \
    -n ${NAMESPACE} \
    -l app.kubernetes.io/component=pxc \
    --no-headers 2>/dev/null | grep -q .
do
    echo '[INFO] Waiting for PXC pod creation...'
    sleep 5
done
"

echo
echo
echo "[STEP] Validate PXC cluster health"

PXC_ROOT_PASSWORD="$(
    kubectl get secret pxc-db-secrets \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.root}' 2>/dev/null |
        base64 -d
)"

if [[ -z "${PXC_ROOT_PASSWORD}" ]]; then
    echo "[ERROR] Unable to read PXC root credential from pxc-db-secrets"
    exit 1
fi

PXC_HEALTH_TIMEOUT=900
PXC_HEALTH_START="$(date +%s)"

while true; do
    PXC_TARGET="$(
        kubectl get pxc "${PXC_CLUSTER_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.spec.pxc.size}' 2>/dev/null || true
    )"

    if [[ ! "${PXC_TARGET}" =~ ^[0-9]+$ ]] || (( PXC_TARGET < 1 )); then
        echo "[ERROR] Invalid PXC target size: ${PXC_TARGET:-empty}"
        unset PXC_ROOT_PASSWORD
        exit 1
    fi

    PXC_HEALTHY=0

    for (( ordinal=0; ordinal<PXC_TARGET; ordinal++ )); do
        POD="${PXC_CLUSTER_NAME}-pxc-${ordinal}"

        POD_READY="$(
            kubectl get pod "${POD}" \
                -n "${NAMESPACE}" \
                -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' \
                2>/dev/null || true
        )"

        if [[ "${POD_READY}" != "True" ]]; then
            echo "[INFO] ${POD}: Pod Ready=${POD_READY:-<empty>}"
            continue
        fi

        WSREP_RESULT="$(
            kubectl exec \
                -n "${NAMESPACE}" \
                "${POD}" \
                -c pxc -- \
                env MYSQL_ROOT_PASSWORD="${PXC_ROOT_PASSWORD}" \
                sh -c '
                    mysql \
                        -h127.0.0.1 \
                        -P3306 \
                        -uroot \
                        -p"${MYSQL_ROOT_PASSWORD}" \
                        -N \
                        -B \
                        -e "
                            SELECT
                                (SELECT VARIABLE_VALUE
                                 FROM performance_schema.global_status
                                 WHERE VARIABLE_NAME=\"wsrep_local_state_comment\"),
                                (SELECT VARIABLE_VALUE
                                 FROM performance_schema.global_status
                                 WHERE VARIABLE_NAME=\"wsrep_cluster_status\"),
                                (SELECT VARIABLE_VALUE
                                 FROM performance_schema.global_status
                                 WHERE VARIABLE_NAME=\"wsrep_ready\"),
                                (SELECT VARIABLE_VALUE
                                 FROM performance_schema.global_status
                                 WHERE VARIABLE_NAME=\"wsrep_cluster_size\");
                        "
                ' 2>/dev/null || true
        )"

        IFS=$'\t' read -r WSREP_STATE WSREP_CLUSTER WSREP_READY WSREP_SIZE <<< "${WSREP_RESULT}"

        if [[ "${WSREP_STATE}" == "Synced" &&
              "${WSREP_CLUSTER}" == "Primary" &&
              "${WSREP_READY}" == "ON" &&
              "${WSREP_SIZE}" == "${PXC_TARGET}" ]]
        then
            echo "[OK] ${POD}: Synced / Primary / wsrep_ready=ON / cluster_size=${WSREP_SIZE}"
            PXC_HEALTHY=$((PXC_HEALTHY + 1))
        else
            echo "[INFO] ${POD}: WSREP not converged"
            echo "       state=${WSREP_STATE:-<empty>}"
            echo "       cluster=${WSREP_CLUSTER:-<empty>}"
            echo "       wsrep_ready=${WSREP_READY:-<empty>}"
            echo "       cluster_size=${WSREP_SIZE:-<empty>}"
        fi
    done

    ELAPSED=$(( $(date +%s) - PXC_HEALTH_START ))

    echo "[INFO] PXC health: ${PXC_HEALTHY}/${PXC_TARGET} (${ELAPSED}s)"

    if [[ "${PXC_HEALTHY}" -eq "${PXC_TARGET}" ]]; then
        echo "[OK] PXC cluster health converged"
        unset PXC_ROOT_PASSWORD
        break
    fi

    if (( ELAPSED >= PXC_HEALTH_TIMEOUT )); then
        echo "[ERROR] PXC cluster health did not converge within ${PXC_HEALTH_TIMEOUT}s"
        unset PXC_ROOT_PASSWORD
        exit 1
    fi

    sleep 10
done


###############################################################################
# Validation
###############################################################################

echo
echo "[STEP] Validate cluster"

kubectl get pxc -n "${NAMESPACE}"
kubectl get pods -n "${NAMESPACE}"
kubectl get pvc -n "${NAMESPACE}"
kubectl get svc -n "${NAMESPACE}"

echo
echo "[OK] PXC deployment complete"
echo "[OK] Backup storage: ${BACKUP_STORAGE_NAME}"
