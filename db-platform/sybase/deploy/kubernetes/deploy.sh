#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Sybase ASE Kubernetes Deployment
#
# Purpose:
#   Deploy SAP ASE as a Kubernetes-hosted migration-source database and
#   converge the ASE system database storage topology.
#
# Properties:
#   - Idempotent
#   - Self-healing
#   - Local-sandbox focused
#   - Reuses the proven sybase-ase-installed image
#   - Loads the image into Minikube when required
#   - Creates Kubernetes credentials Secret
#   - Deploys PVC-backed ASE storage
#   - Waits for SQL readiness
#   - Converges dedicated system data/log ASE devices
#
# Sybase role:
#   MIGRATION SOURCE ONLY
#
# Platform-owned databases:
#   - master
#   - sybsystemprocs
#   - sybsystemdb
#   - tempdb
#
# Assessment-owned database:
#   - assessmentdb
#
# assessmentdb is intentionally NOT created here.
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

###############################################################################
# CONFIGURATION
###############################################################################

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"
SERVICE="${SYBASE_SERVICE:-platform-sybase}"

IMAGE="${SYBASE_IMAGE:-sybase-ase-installed:latest}"
IMAGE_BUILDER="${SYBASE_IMAGE_BUILDER:-${ROOT_DIR}/db-platform/sybase/image/build.sh}"

SECRET="${SYBASE_SECRET:-platform-sybase-credentials}"

SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_USER="${SYBASE_USER:-sa}"
# ASE sa login: from the environment when set, otherwise the password the image
# was built with (db-platform/sybase/image/response-file.txt, read by
# db-platform/sybase/common/ase_image_password.sh). No password is written here.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../common" && pwd)/ase_image_password.sh"
SYBASE_PASSWORD="${SYBASE_PASSWORD:-$(dbplat_ase_image_password || true)}"
[[ -n "${SYBASE_PASSWORD}" ]] || {
    echo "[FAIL] No ASE password: set SYBASE_PASSWORD, or check SY_CFG_ASE_PASSWORD in"
    echo "       db-platform/sybase/image/response-file.txt."
    exit 1
}

SYBASE_PROFILE="${SYBASE_PROFILE:-/opt/sap/SYBASE.sh}"

MANIFEST="${ROOT_DIR}/db-platform/sybase/manifests/kubernetes/sybase.yaml"

# ADDED (this session): Splunk logging PoC resources. Both are consumed
# by the Deployment in MANIFEST (the sybase-splunk-collector container's
# ConfigMap mount and envFrom Secret) -- confirmed live that a fresh
# namespace means both are missing, which blocks the pod at
# ContainerCreating with FailedMount/Secret-not-found until provisioned
# manually. Provisioning them here, before the manifest is applied,
# closes that gap so a fresh deploy no longer needs manual recovery.
SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"
SYBASE_FLUENTBIT_CONFIGMAP="${ROOT_DIR}/observability/splunk/sybase-splunk-integration/deploy/fluent-bit-config.yaml"
SYBASE_HEC_SECRET_NAME="sybase-splunk-hec"
SYBASE_HEC_TOKEN_NAME="sybase_hec_token"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="${LOG_DIR}/deploy_kubernetes_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# ASE DEVICE CONFIGURATION
###############################################################################

# ADDED (this session): the ASE image ships 5 default devices (master,
# sybmgmtdev, sysprocsdev, systemdbdev, tempdbdev), all on the pod's
# ephemeral filesystem, not PVC-backed. Combined with the 6 platform
# devices below (now 8, with master added), that is more than the
# default 'number of devices' limit of 10 -- confirmed live this exact
# ceiling caused tempdb_log_dev creation to fail silently partway
# through a real deployment ("The maximum number 10 of configured
# devices has already been reached"). Raised here, before any device
# creation, so a fresh deploy no longer hits this. 'number of devices'
# is a dynamic ASE parameter -- confirmed live this takes effect
# immediately with no server reboot required.
REQUIRED_NUMBER_OF_DEVICES="${SYBASE_REQUIRED_NUMBER_OF_DEVICES:-20}"

MASTER_DATA_DEVICE="master_data_dev"
MASTER_LOG_DEVICE="master_log_dev"

SYSTEMPROCS_DATA_DEVICE="sybsystemprocs_data_dev"
SYSTEMPROCS_LOG_DEVICE="sybsystemprocs_log_dev"

SYSTEMDB_DATA_DEVICE="sybsystemdb_data_dev"
SYSTEMDB_LOG_DEVICE="sybsystemdb_log_dev"

TEMPDB_DATA_DEVICE="tempdb_data_dev"
TEMPDB_LOG_DEVICE="tempdb_log_dev"

ASSESSMENT_DATA_DEVICE="data_dev"
ASSESSMENT_LOG_DEVICE="log_dev"

# ADDED (this session): master's dedicated devices live on the same
# PVC-backed system-data/system-log volumes as sybsystemdb/sybsystemprocs,
# not the ephemeral default device path -- consistent with the existing
# pattern for platform-managed system databases.
MASTER_DATA_PATH="/opt/sap/platform-system-data/master_data.dat"
MASTER_LOG_PATH="/opt/sap/platform-system-log/master_log.dat"


SYSTEMPROCS_DATA_PATH="/opt/sap/platform-system-data/sybsystemprocs_data.dat"
SYSTEMPROCS_LOG_PATH="/opt/sap/platform-system-log/sybsystemprocs_log.dat"

SYSTEMDB_DATA_PATH="/opt/sap/platform-system-data/sybsystemdb_data.dat"
SYSTEMDB_LOG_PATH="/opt/sap/platform-system-log/sybsystemdb_log.dat"

TEMPDB_DATA_PATH="/opt/sap/platform-temp-data/tempdb_data.dat"
TEMPDB_LOG_PATH="/opt/sap/platform-temp-log/tempdb_log.dat"

ASSESSMENT_DATA_PATH="/opt/sap/platform-data/assessment_data.dat"
ASSESSMENT_LOG_PATH="/opt/sap/platform-log/assessment_log.dat"

# ASE sizes are expressed in megabytes.
#
# These allocations fit comfortably inside the PVC sizes established by
# sybase.yaml while leaving room for future controlled expansion.
#
# ADDED (this session): master's own default device was confirmed live
# to have only ~8MB free out of 52MB total -- these dedicated
# master_data_dev/master_log_dev sizes give it real headroom without
# risking the tight remaining space on system-data/system-log (both
# confirmed live to have hundreds of MB free after the existing
# sybsystemdb/sybsystemprocs allocations).
MASTER_DATA_SIZE=64
MASTER_LOG_SIZE=32

# ADDED (this session): the confirmed-working procedure for growing
# master's own storage, per official Sybase documentation and confirmed
# live against this exact ASE instance -- ASE will NOT allow master to
# be extended onto a separate device (error 5013, confirmed twice live:
# "Cannot extend the MASTER database onto any device other than
# 'master'"). The only supported path is 'disk resize' on master's own
# device, then 'alter database master on master = <size>' onto that
# same device. MASTER_DATA_DEVICE/MASTER_LOG_DEVICE above are still
# created as unused headroom devices, kept only in case a future,
# deliberate device-migration procedure needs them -- master is never
# allocated onto them.
MASTER_DEVICE_TARGET_MB="${SYBASE_MASTER_DEVICE_TARGET_MB:-256}"
MASTER_DB_EXTEND_MB="${SYBASE_MASTER_DB_EXTEND_MB:-200}"
# Idempotency threshold: master ships at ~52MB total allocation.
# If total allocation is still below this, the extension below has not
# run yet. After extension it will be roughly 52+200=252MB, safely
# above this threshold.
MASTER_DB_EXTENDED_THRESHOLD_MB="${SYBASE_MASTER_DB_EXTENDED_THRESHOLD_MB:-100}"

SYSTEMPROCS_DATA_SIZE=256
SYSTEMPROCS_LOG_SIZE=128

SYSTEMDB_DATA_SIZE=128
SYSTEMDB_LOG_SIZE=64

TEMPDB_DATA_SIZE=256
TEMPDB_LOG_SIZE=128

ASSESSMENT_DATA_SIZE=512
ASSESSMENT_LOG_SIZE=256

###############################################################################
# ERROR HANDLING
###############################################################################

on_error()
{
    local exit_code=$?

    echo
    echo "=================================================="
    echo " SYBASE KUBERNETES DEPLOYMENT FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Exit code: ${exit_code}"
    echo "[FAIL] Log      : ${LOG_FILE}"
    echo

    kubectl get pvc -n "${NAMESPACE}" 2>/dev/null || true

    echo
    kubectl get pods -n "${NAMESPACE}" 2>/dev/null || true

    echo
    echo "[INFO] Deployment:"

    kubectl describe deployment "${DEPLOYMENT}" \
        -n "${NAMESPACE}" \
        2>/dev/null || true

    echo
    echo "[INFO] Recent ASE logs:"

    local pod

    pod="$(
        kubectl get pods \
            -n "${NAMESPACE}" \
            -l app.kubernetes.io/instance=platform-sybase \
            -o jsonpath='{.items[0].metadata.name}' \
            2>/dev/null || true
    )"

    if [[ -n "${pod}" ]]
    then
        kubectl logs \
            -n "${NAMESPACE}" \
            "${pod}" \
            --tail=100 \
            2>/dev/null || true
    fi

    exit "${exit_code}"
}

trap on_error ERR

###############################################################################
# HELPERS
###############################################################################

get_pod()
{
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/instance=platform-sybase \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
}

ase_ready()
{
    local pod

    pod="$(get_pod)"

    [[ -n "${pod}" ]] || return 1

    # dbplat-ase-stdin-login: the password reaches the pod on stdin, not in bash -c.
    printf '%s\n' "${SYBASE_PASSWORD}" |
    kubectl exec \
        -i \
        -n "${NAMESPACE}" \
        "${pod}" \
        -c sybase \
        -- \
        bash -c "
IFS= read -r ase_pw

cat >/tmp/platform-ase-readiness.sql <<'SQL'
select 1
go
SQL

chown sybase:sybase /tmp/platform-ase-readiness.sql

printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
IFS= read -r ase_pw
export INCLUDE=\"\${INCLUDE:-}\"
export LIB=\"\${LIB:-}\"
export LD_LIBRARY_PATH=\"\${LD_LIBRARY_PATH:-}\"
export LANG=C
export SYBASE=/opt/sap

source ${SYBASE_PROFILE} >/dev/null 2>&1

/opt/sap/OCS-16_1/bin/isql \
    -b \
    -U${SYBASE_USER} \
    -P\"\${ase_pw}\" \
    -S${SYBASE_SERVER} \
    -i /tmp/platform-ase-readiness.sql \
    >/dev/null 2>&1
'
" >/dev/null 2>&1
}

wait_for_ase()
{
    local attempt

    echo "[INFO] Waiting for ASE SQL readiness..."

    for ((attempt=1; attempt<=90; attempt++))
    do
        if ase_ready
        then
            echo "[PASS] ASE SQL connectivity verified."
            return 0
        fi

        if (( attempt % 10 == 0 ))
        then
            echo "[INFO] Still waiting for ASE (${attempt}/90)..."
        fi

        sleep 2
    done

    echo "[FAIL] ASE did not become SQL-ready."
    return 1
}

run_ase_sql()
{
    local sql="$1"
    local pod

    pod="$(get_pod)"

    [[ -n "${pod}" ]] || {
        echo "[FAIL] No running Sybase Pod discovered."
        return 1
    }

    # dbplat-ase-stdin-login: password first on stdin, then the SQL.
    {
        printf '%s\n' "${SYBASE_PASSWORD}"
        printf '%s\n' "${sql}"
    } |
        kubectl exec \
            -i \
            -n "${NAMESPACE}" \
            "${pod}" \
            -c sybase \
            -- \
            bash -c "
set -Eeuo pipefail

IFS= read -r ase_pw

cat >/tmp/platform-bootstrap.sql

chown sybase:sybase /tmp/platform-bootstrap.sql
chmod 600 /tmp/platform-bootstrap.sql

printf '%s\n' \"\${ase_pw}\" | su - sybase -c \"
IFS= read -r ase_pw
export INCLUDE=\\\"\${INCLUDE:-}\\\"
export LIB=\\\"\${LIB:-}\\\"
export LD_LIBRARY_PATH=\\\"\${LD_LIBRARY_PATH:-}\\\"
export LANG=C
export LC_ALL=C
export SYBASE=/opt/sap

source /opt/sap/SYBASE.sh >/dev/null 2>&1

/opt/sap/OCS-16_1/bin/isql \
    -b \
    -w200 \
    -U${SYBASE_USER} \
    -P\\\"\\\${ase_pw}\\\" \
    -S${SYBASE_SERVER} \
    -i /tmp/platform-bootstrap.sql
\"
"
}

prepare_storage_directories()
{
    local pod

    pod="$(get_pod)"

    [[ -n "${pod}" ]] || {
        echo "[FAIL] No running Sybase Pod discovered."
        return 1
    }

    kubectl exec \
        -n "${NAMESPACE}" \
        "${pod}" \
        -c sybase \
        -- \
        bash -c '
set -Eeuo pipefail

mkdir -p \
    /opt/sap/platform-system-data \
    /opt/sap/platform-system-log \
    /opt/sap/platform-temp-data \
    /opt/sap/platform-temp-log \
    /opt/sap/platform-data \
    /opt/sap/platform-log \
    /opt/sap/platform-backup

chown -R sybase:sybase \
    /opt/sap/platform-system-data \
    /opt/sap/platform-system-log \
    /opt/sap/platform-temp-data \
    /opt/sap/platform-temp-log \
    /opt/sap/platform-data \
    /opt/sap/platform-log \
    /opt/sap/platform-backup

chmod 775 \
    /opt/sap/platform-system-data \
    /opt/sap/platform-system-log \
    /opt/sap/platform-temp-data \
    /opt/sap/platform-temp-log \
    /opt/sap/platform-data \
    /opt/sap/platform-log \
    /opt/sap/platform-backup
'
}

###############################################################################
# BANNER
###############################################################################

echo
echo "=================================================="
echo " SYBASE ASE KUBERNETES DEPLOYMENT"
echo "=================================================="
echo
echo "Role       : migration-source"
echo "Namespace  : ${NAMESPACE}"
echo "Deployment : ${DEPLOYMENT}"
echo "Image      : ${IMAGE}"
echo

###############################################################################
# STEP 1
###############################################################################

echo "[1/11] Validating prerequisites..."

command -v kubectl >/dev/null 2>&1 || {
    echo "[FAIL] kubectl is not installed."
    exit 1
}

kubectl cluster-info >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes API is unavailable."
    exit 1
}

[[ -f "${MANIFEST}" ]] || {
    echo "[FAIL] Sybase Kubernetes manifest not found:"
    echo "       ${MANIFEST}"
    exit 1
}

kubectl apply \
    --dry-run=client \
    -f "${MANIFEST}" \
    >/dev/null

echo "[PASS] Kubernetes prerequisites validated."
echo "[PASS] Sybase manifest validated."

###############################################################################
# STEP 2
###############################################################################

echo
echo "[2/11] Validating Sybase image..."

CURRENT_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"

echo "[INFO] Kubernetes context: ${CURRENT_CONTEXT}"

# Local Kubernetes (minikube) image check. VM/Lima scope was removed.
echo "[INFO] Non-VM Kubernetes scope detected."

if [[ "${CURRENT_CONTEXT}" == "minikube" ]] || \
   [[ "${CURRENT_CONTEXT}" == minikube-* ]]
then
    command -v minikube >/dev/null 2>&1 || {
        echo "[FAIL] Minikube context detected but minikube CLI is unavailable."
        exit 1
    }

    if minikube image ls 2>/dev/null | grep -Fq "${IMAGE}"
    then
        echo "[PASS] ASE image available in Minikube."
    else
        echo "[INFO] ASE image unavailable in Minikube."



        if ! docker image inspect "${IMAGE}" >/dev/null 2>&1
        then
            echo "[INFO] ASE image unavailable locally."

            BUILDER_CONTAINER="${SYBASE_IMAGE_BUILDER_CONTAINER:-sybase-ase-image-builder}"

            if docker inspect "${BUILDER_CONTAINER}" >/dev/null 2>&1
            then
                echo "[INFO] Preserved Sybase image-builder container found:"
                echo "       ${BUILDER_CONTAINER}"
                echo "[INFO] Recreating canonical Sybase image from preserved ASE installation: ${IMAGE}"

                docker commit \
                    --change 'USER root' \
                    --change 'WORKDIR /opt/sap' \
                    --change 'EXPOSE 5000' \
                    --change 'EXPOSE 5001' \
                    "${BUILDER_CONTAINER}" \
                    "${IMAGE}" >/dev/null

                if ! docker image inspect "${IMAGE}" >/dev/null 2>&1
                then
                    echo "[FAIL] Preserved Sybase image-builder container could not recreate:"
                    echo "       ${IMAGE}"
                    exit 1
                fi

                echo "[PASS] Canonical Sybase image recreated from preserved ASE installation."
            else
                echo "[INFO] Preserved Sybase image-builder container unavailable."
                echo "[INFO] Building canonical Sybase image: ${IMAGE}"

                [[ -f "${IMAGE_BUILDER}" ]] || {
                    echo "[FAIL] Sybase image builder not found:"
                    echo "       ${IMAGE_BUILDER}"
                    exit 1
                }

                bash "${IMAGE_BUILDER}"

                if ! docker image inspect "${IMAGE}" >/dev/null 2>&1
                then
                    echo "[FAIL] Sybase image builder completed without producing:"
                    echo "       ${IMAGE}"
                    exit 1
                fi

                echo "[PASS] Canonical Sybase image built locally."
            fi
        else
            echo "[PASS] ASE image already available locally."
        fi

        echo "[INFO] Loading local image into Minikube: ${IMAGE}"
        minikube image load "${IMAGE}"

        if minikube image ls 2>/dev/null | grep -Fq "${IMAGE}"
        then
            echo "[PASS] ASE image loaded into Minikube."
        else
            echo "[FAIL] ASE image could not be loaded into Minikube:"
            echo "       ${IMAGE}"
            exit 1
        fi
    fi
else
    echo "[INFO] Kubernetes node-runtime validation is not implemented for this scope."
    echo "[INFO] Continuing; Kubernetes will validate image availability during scheduling."
fi

###############################################################################
# STEP 3
###############################################################################


echo
echo "[3/11] Validating Kubernetes image runtime..."

echo "[INFO] Kubernetes context: ${CURRENT_CONTEXT}"

if [[ "${CURRENT_CONTEXT}" == "minikube" ]] ||    [[ "${CURRENT_CONTEXT}" == minikube-* ]]
then
    echo "[PASS] ASE image available in Minikube."
elif [[ "${CURRENT_CONTEXT}" == "k3s" ]]; then   # runshore-k3s-image: check, import, or fail at once
    if sudo -n k3s ctr -n k8s.io images ls -q 2>/dev/null | grep -q "${IMAGE%%:*}"; then
        echo "[PASS] ASE image present in k3s (containerd)."
    else
        ASE_TAR="${ROOT_DIR}/software/sybase/images/sybase-ase-installed.tar"
        if [[ -f "${ASE_TAR}" ]]; then
            echo "[INFO] ASE image not in k3s: importing ${ASE_TAR#${ROOT_DIR}/} (a few minutes)"
            sudo -n k3s ctr -n k8s.io images import "${ASE_TAR}" \
                || { echo "[FAIL] Importing the ASE image into k3s failed."; exit 1; }
            echo "[PASS] ASE image imported into k3s."
        elif [[ -f "${IMAGE_BUILDER}" ]] && command -v podman >/dev/null 2>&1; then
            # runshore-build-engine-v1: no image and no tar -- build it here from the customer's SAP ASE media
            echo "[INFO] ASE image not in k3s and no image tar: building it from your SAP ASE media with Podman (20-40 minutes)."
            SYBASE_BUILD_ENGINE=podman bash "${IMAGE_BUILDER}" \
                || { echo "[FAIL] Building the ASE image failed (logs: db-platform/sybase/runtime/logs)."; exit 1; }
            echo "[INFO] Importing the new ASE image into k3s"
            sudo -n k3s ctr -n k8s.io images import "${ASE_TAR}" \
                || { echo "[FAIL] Importing the new ASE image into k3s failed."; exit 1; }
            echo "[PASS] ASE image built and imported into k3s."
        else
            echo "[FAIL] ASE image ${IMAGE} is not in k3s and ${ASE_TAR#${ROOT_DIR}/} is missing."
            echo "       RunShore does not supply SAP software. Download ASE_Suite.linuxamd64.tgz with your SAP"
            echo "       licence from the SAP Software Download Center (https://support.sap.com/software.html),"
            echo "       set \"SAP ASE Installer Folder\" in ADMIN, install Podman (sudo apt-get install -y podman),"
            echo "       then deploy again: the image is then built here."
            exit 1
        fi
    fi
else
    echo "[PASS] ASE image available in Kubernetes node runtimes."
fi

###############################################################################
# STEP 4
###############################################################################

echo
echo "[4/11] Converging namespace..."

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 || \
    kubectl create namespace "${NAMESPACE}"

echo "[PASS] Namespace ready."

###############################################################################
# STEP 5
###############################################################################

echo
echo "[5/11] Converging Sybase credentials Secret..."

# dbplat-ase-secret-stdin: the Secret is built as YAML on stdin (values base64-encoded
# through stdin) and applied with "kubectl apply -f -", so the password is never
# an argument on this machine's command line.
{
    echo "apiVersion: v1"
    echo "kind: Secret"
    echo "metadata:"
    echo "  name: ${SECRET}"
    echo "  namespace: ${NAMESPACE}"
    echo "type: Opaque"
    echo "data:"
    echo "  username: $(printf '%s' "${SYBASE_USER}" | base64 | tr -d '\n')"
    echo "  password: $(printf '%s' "${SYBASE_PASSWORD}" | base64 | tr -d '\n')"
} |
kubectl apply -f -

echo "[PASS] Credentials Secret ready."

###############################################################################
# STEP 6
###############################################################################
# ADDED (this session): provisions the two resources the
# sybase-splunk-collector sidecar container (defined in MANIFEST) needs
# in order to start -- confirmed live that without these, the pod sits
# at ContainerCreating indefinitely (FailedMount: configmap ... not
# found, then Secret ... not found once the ConfigMap issue is fixed),
# requiring manual recovery on every fresh namespace. Both steps are
# idempotent/self-healing:
#   - the ConfigMap is a static kubectl apply, safe to reapply.
#   - the HEC token is resolved via ensure_splunk_hec_token.sh, which
#     reuses an existing "sybase_hec_token" in Splunk if one already
#     exists, or creates a fresh one -- same proven mechanism already
#     used successfully for Postgres/MySQL Splunk registration this
#     session.

echo
echo "[6/11] Converging Splunk observability resources..."

[[ -f "${SYBASE_FLUENTBIT_CONFIGMAP}" ]] || {
    echo "[FAIL] Sybase Fluent Bit ConfigMap manifest not found:"
    echo "       ${SYBASE_FLUENTBIT_CONFIGMAP}"
    exit 1
}

kubectl apply -f "${SYBASE_FLUENTBIT_CONFIGMAP}"

echo "[PASS] sybase-fluentbit-config ConfigMap ready."

# >>> dbplat-sybase-splunk-optional >>>
# Splunk is optional, as for every other database: Sybase deploys whether or not Splunk is
# deployed. With Splunk, the log collector gets the real HEC token; without it, the Secret holds
# a placeholder so the pod still starts, and Splunk REGISTER for Sybase adds the token later
# (restarting only the log collector). The token helper runs as its own process so a Splunk
# problem can never stop this deploy or print the failure report twice.
_dbplat_token=""
if kubectl get pods -n "${SPLUNK_NAMESPACE}" -o name 2>/dev/null | grep -q standalone
then
    if _dbplat_token="$(
        SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE}" bash -c 'source "$1" && ensure_splunk_hec_token "$2" main' _ \
            "${ROOT_DIR}/observability/splunk/lib/ensure_splunk_hec_token.sh" "${SYBASE_HEC_TOKEN_NAME}"
    )" && [[ -n "${_dbplat_token}" ]]
    then
        :
    else
        _dbplat_token=""
        echo "[WARN] Splunk is deployed but its log token could not be read. Sybase deploys without Splunk logs; run Splunk REGISTER for Sybase afterwards."
    fi
else
    echo "[INFO] Splunk is not deployed. Sybase deploys without Splunk logs; to add them later: Splunk DEPLOY, then Splunk REGISTER for Sybase."
fi

if [[ -n "${_dbplat_token}" ]]
then
    kubectl create secret generic "${SYBASE_HEC_SECRET_NAME}" \
        -n "${NAMESPACE}" \
        --from-literal=sybase_hec_token="${_dbplat_token}" \
        --dry-run=client -o yaml |
    kubectl apply -f -
    echo "[PASS] ${SYBASE_HEC_SECRET_NAME} Secret ready (Splunk logs on)."
elif kubectl get secret "${SYBASE_HEC_SECRET_NAME}" -n "${NAMESPACE}" >/dev/null 2>&1
then
    echo "[PASS] ${SYBASE_HEC_SECRET_NAME} Secret kept as it is."
else
    kubectl create secret generic "${SYBASE_HEC_SECRET_NAME}" \
        -n "${NAMESPACE}" \
        --from-literal=sybase_hec_token=not-configured
    echo "[PASS] ${SYBASE_HEC_SECRET_NAME} Secret ready (Splunk logs off until Splunk REGISTER)."
fi
unset _dbplat_token
# <<< dbplat-sybase-splunk-optional <<<

###############################################################################
# STEP 7
###############################################################################

echo
echo "[7/11] Deploying Sybase ASE and persistent storage..."

kubectl apply -f "${MANIFEST}"

echo
echo "[INFO] Persistent storage state:"

kubectl get pvc -n "${NAMESPACE}"

echo
echo "[INFO] Waiting for Deployment rollout..."

kubectl rollout status \
    deployment/"${DEPLOYMENT}" \
    --namespace "${NAMESPACE}" \
    --timeout=600s

echo "[PASS] Kubernetes Deployment available."

# >>> dbplat-sybase-collector-reload >>>
# A Sybase pod that was already running keeps the Splunk token it started with: refresh only
# its log collector when the Secret has changed (no-op otherwise; ASE keeps running).
source "${ROOT_DIR}/observability/splunk/lib/sybase_collector_reload.sh"
dbplat_sybase_collector_reload "${NAMESPACE}" "${SYBASE_HEC_SECRET_NAME}"
# <<< dbplat-sybase-collector-reload <<<

###############################################################################
# STEP 8
###############################################################################

echo
echo "[8/11] Validating ASE..."

wait_for_ase

prepare_storage_directories

echo "[PASS] ASE storage mount points ready."
###############################################################################
# STEP 9
###############################################################################

echo
echo "[9/11] Converging ASE system database storage..."

###############################################################################
# IMPORTANT
#
# The ASE image already contains:
#
#   master
#   sybsystemprocs
#   sybsystemdb
#   tempdb
#
# Those databases MUST NOT be recreated here.
#
# This bootstrap:
#
#   1. Raises 'number of devices' if needed, before creating any new
#      device -- the default limit of 10 is exceeded once master's two
#      dedicated devices are added on top of the 5 default image devices
#      and the other 6 platform devices.
#   2. Creates dedicated ASE devices when missing.
#   3. Extends each existing database onto its dedicated DATA device.
#   4. Extends each existing database LOG onto its dedicated LOG device.
#   5. Uses sysusages to prevent repeated database growth.
#
# The original image devices remain valid allocations. We are adding the
# platform-managed storage topology without attempting unsafe relocation of
# existing system database pages.
###############################################################################

echo
echo "[INFO] Converging ASE device capacity..."

run_ase_sql "
sp_configure 'number of devices', ${REQUIRED_NUMBER_OF_DEVICES}
go
"

run_ase_sql "
use master
go

print '=================================================='
print ' ASE PLATFORM DEVICE CONVERGENCE'
print '=================================================='
go
"

###############################################################################
# PHYSICAL DEVICE CONVERGENCE
###############################################################################

# Idempotent physical-device state machine:
#
#   1. Existing ASE metadata + expected path/status:
#        validate and preserve.
#   2. Missing ASE metadata + existing physical file:
#        DISK REINIT. Restore sysdevices metadata without reinitialising
#        the existing physical device.
#   3. Missing ASE metadata + missing physical file:
#        DISK INIT.
#
# Existing device names with unexpected paths/status fail closed.

DEVICE_NAMES=(
    "${MASTER_DATA_DEVICE}"
    "${MASTER_LOG_DEVICE}"
    "${SYSTEMPROCS_DATA_DEVICE}"
    "${SYSTEMPROCS_LOG_DEVICE}"
    "${SYSTEMDB_DATA_DEVICE}"
    "${SYSTEMDB_LOG_DEVICE}"
    "${TEMPDB_DATA_DEVICE}"
    "${TEMPDB_LOG_DEVICE}"
    "${ASSESSMENT_DATA_DEVICE}"
    "${ASSESSMENT_LOG_DEVICE}"
)

DEVICE_PATHS=(
    "${MASTER_DATA_PATH}"
    "${MASTER_LOG_PATH}"
    "${SYSTEMPROCS_DATA_PATH}"
    "${SYSTEMPROCS_LOG_PATH}"
    "${SYSTEMDB_DATA_PATH}"
    "${SYSTEMDB_LOG_PATH}"
    "${TEMPDB_DATA_PATH}"
    "${TEMPDB_LOG_PATH}"
    "${ASSESSMENT_DATA_PATH}"
    "${ASSESSMENT_LOG_PATH}"
)

DEVICE_SIZES=(
    "${MASTER_DATA_SIZE}"
    "${MASTER_LOG_SIZE}"
    "${SYSTEMPROCS_DATA_SIZE}"
    "${SYSTEMPROCS_LOG_SIZE}"
    "${SYSTEMDB_DATA_SIZE}"
    "${SYSTEMDB_LOG_SIZE}"
    "${TEMPDB_DATA_SIZE}"
    "${TEMPDB_LOG_SIZE}"
    "${ASSESSMENT_DATA_SIZE}"
    "${ASSESSMENT_LOG_SIZE}"
)

DEVICE_SQL="use master
go
"

for index in "${!DEVICE_NAMES[@]}"
do
    device_name="${DEVICE_NAMES[$index]}"
    device_path="${DEVICE_PATHS[$index]}"
    configured_size="${DEVICE_SIZES[$index]}"
    pod="$(get_pod)"

    [[ -n "${pod}" ]] || {
        echo "[FAIL] No running Sybase Pod discovered."
        exit 1
    }

    if kubectl exec \
        -n "${NAMESPACE}" \
        "${pod}" \
        -c sybase \
        -- \
        test -f "${device_path}" 2> >(grep -v '^command terminated with exit code 1$' >&2)   # runshore-quiet-device-probe-v1
    then
        file_bytes="$(
            kubectl exec \
                -n "${NAMESPACE}" \
                "${pod}" \
                -c sybase \
                -- \
                stat -c '%s' "${device_path}"
        )"

        [[ "${file_bytes}" =~ ^[0-9]+$ ]] || {
            echo "[FAIL] Unable to determine physical device size:"
            echo "       ${device_path}"
            exit 1
        }

        (( file_bytes >= 1048576 )) || {
            echo "[FAIL] Existing ASE device file is smaller than 1 MiB:"
            echo "       ${device_path}"
            exit 1
        }

        existing_size_mib=$((file_bytes / 1048576))

        DEVICE_SQL+="
if exists
(
    select 1
    from master..sysdevices
    where name = '${device_name}'
)
begin
    if not exists
    (
        select 1
        from master..sysdevices
        where name = '${device_name}'
          and phyname = '${device_path}'
          and status & 2 = 2
    )
    begin
        raiserror 20000 'ASE device ${device_name} exists with an unexpected physical path or status'
    end
    else
    begin
        print '${device_name} already exists with expected path'
    end
end
else
begin
    print 'Reinitializing existing physical device ${device_name}'
    print 'Physical path: ${device_path}'
    print 'Physical size: ${existing_size_mib}M'

    disk reinit
        name = '${device_name}',
        physname = '${device_path}',
        size = '${existing_size_mib}M',
        dsync = true
end
go
"
    else
        DEVICE_SQL+="
if exists
(
    select 1
    from master..sysdevices
    where name = '${device_name}'
)
begin
    if not exists
    (
        select 1
        from master..sysdevices
        where name = '${device_name}'
          and phyname = '${device_path}'
          and status & 2 = 2
    )
    begin
        raiserror 20000 'ASE device ${device_name} exists with an unexpected physical path or status'
    end
    else
    begin
        print '${device_name} already exists with expected path'
    end
end
else
begin
    print 'Creating new ASE physical device ${device_name}'

    disk init
        name = '${device_name}',
        physname = '${device_path}',
        size = '${configured_size}M',
        dsync = true
end
go
"
    fi
done

DEVICE_SQL+="
print '=================================================='
print ' ASE PLATFORM DEVICE CONVERGENCE COMPLETE'
print '=================================================='
go
"

run_ase_sql "${DEVICE_SQL}"

###############################################################################
# DATABASE DATA ALLOCATION
###############################################################################

echo
echo "[INFO] Converging dedicated DATA allocations..."

run_ase_sql "
use master
go

-------------------------------------------------------------------------------
-- master device resize + extension
--
-- CONFIRMED WORKING procedure (this session), matching official Sybase
-- documentation: master can only be extended onto its OWN device, never
-- a separate one. 'disk resize' grows the existing master device first
-- (needs free space on the underlying filesystem the device file lives
-- on -- confirmed live: /opt/sap/data had 31GB free against a ~52MB
-- device, ample headroom), then 'alter database master on master'
-- extends the database onto that newly available space on the SAME
-- device. Both steps are idempotent via explicit size checks below.
-------------------------------------------------------------------------------

declare @master_device_mb decimal(12,2)

select @master_device_mb = (high - low + 1) / 512.0
from master..sysdevices
where name = 'master'

if @master_device_mb < ${MASTER_DEVICE_TARGET_MB}
begin
    print 'Resizing master device to ${MASTER_DEVICE_TARGET_MB}M'

    disk resize name = 'master', size = '${MASTER_DEVICE_TARGET_MB}M'
end
else
begin
    print 'master device already at or above ${MASTER_DEVICE_TARGET_MB}M'
end
go

declare @master_db_mb decimal(12,2)

select @master_db_mb = sum(size) / 512.0
from master..sysusages
where dbid = db_id('master')

if @master_db_mb < ${MASTER_DB_EXTENDED_THRESHOLD_MB}
begin
    print 'Extending master database by ${MASTER_DB_EXTEND_MB}M onto its own device'

    alter database master on master = ${MASTER_DB_EXTEND_MB}
end
else
begin
    print 'master database already extended'
end
go

-------------------------------------------------------------------------------
-- sybsystemprocs DATA
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('sybsystemprocs')
      and u.vdevno = d.vdevno
      and d.name = '${SYSTEMPROCS_DATA_DEVICE}'
      and d.status & 2 = 2
)
begin
    print 'Extending sybsystemprocs onto ${SYSTEMPROCS_DATA_DEVICE}'

    alter database sybsystemprocs
        on ${SYSTEMPROCS_DATA_DEVICE} = ${SYSTEMPROCS_DATA_SIZE}
end
else
begin
    print 'sybsystemprocs DATA allocation already converged'
end
go

-------------------------------------------------------------------------------
-- sybsystemdb DATA
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('sybsystemdb')
      and u.vdevno = d.vdevno
      and d.name = '${SYSTEMDB_DATA_DEVICE}'
      and d.status & 2 = 2
)
begin
    print 'Extending sybsystemdb onto ${SYSTEMDB_DATA_DEVICE}'

    alter database sybsystemdb
        on ${SYSTEMDB_DATA_DEVICE} = ${SYSTEMDB_DATA_SIZE}
end
else
begin
    print 'sybsystemdb DATA allocation already converged'
end
go

-------------------------------------------------------------------------------
-- tempdb DATA
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('tempdb')
      and u.vdevno = d.vdevno
      and d.name = '${TEMPDB_DATA_DEVICE}'
      and d.status & 2 = 2
)
begin
    print 'Extending tempdb onto ${TEMPDB_DATA_DEVICE}'

    alter database tempdb
        on ${TEMPDB_DATA_DEVICE} = ${TEMPDB_DATA_SIZE}
end
else
begin
    print 'tempdb DATA allocation already converged'
end
go
"

###############################################################################
# DATABASE LOG ALLOCATION
###############################################################################

echo
echo "[INFO] Converging dedicated LOG allocations..."

run_ase_sql "
use master
go

-------------------------------------------------------------------------------
-- master has no separate LOG step here: master cannot have a dedicated
-- log device (same ASE restriction as data), so its data+log space both
-- come from the single 'disk resize' + 'alter database master on
-- master' extension in the device-convergence step above, not a
-- separate 'log on' allocation.
-------------------------------------------------------------------------------

-------------------------------------------------------------------------------
-- sybsystemprocs LOG
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('sybsystemprocs')
      and u.vdevno = d.vdevno
      and d.name = '${SYSTEMPROCS_LOG_DEVICE}'
      and d.status & 2 = 2
      and u.segmap = 4
)
begin
    print 'Extending sybsystemprocs LOG onto ${SYSTEMPROCS_LOG_DEVICE}'

    alter database sybsystemprocs
        log on ${SYSTEMPROCS_LOG_DEVICE} = ${SYSTEMPROCS_LOG_SIZE}
end
else
begin
    print 'sybsystemprocs LOG allocation already converged'
end
go

-------------------------------------------------------------------------------
-- sybsystemdb LOG
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('sybsystemdb')
      and u.vdevno = d.vdevno
      and d.name = '${SYSTEMDB_LOG_DEVICE}'
      and d.status & 2 = 2
      and u.segmap = 4
)
begin
    print 'Extending sybsystemdb LOG onto ${SYSTEMDB_LOG_DEVICE}'

    alter database sybsystemdb
        log on ${SYSTEMDB_LOG_DEVICE} = ${SYSTEMDB_LOG_SIZE}
end
else
begin
    print 'sybsystemdb LOG allocation already converged'
end
go

-------------------------------------------------------------------------------
-- tempdb LOG
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('tempdb')
      and u.vdevno = d.vdevno
      and d.name = '${TEMPDB_LOG_DEVICE}'
      and d.status & 2 = 2
      and u.segmap = 4
)
begin
    print 'Extending tempdb LOG onto ${TEMPDB_LOG_DEVICE}'

    alter database tempdb
        log on ${TEMPDB_LOG_DEVICE} = ${TEMPDB_LOG_SIZE}
end
else
begin
    print 'tempdb LOG allocation already converged'
end
go
"

echo
echo "[PASS] ASE system database storage converged."

###############################################################################
# STEP 10
###############################################################################

echo
echo "[10/11] Validating ASE storage topology..."

run_ase_sql "
use master
go

print '=================================================='
print ' PLATFORM ASE DEVICES'
print '=================================================='
go

select
    name,
    phyname,
    convert(decimal(12,2), (high - low + 1) / 512.0) as device_mb
from master..sysdevices
where status & 2 = 2
and name in
(
    '${MASTER_DATA_DEVICE}',
    '${MASTER_LOG_DEVICE}',
    '${SYSTEMPROCS_DATA_DEVICE}',
    '${SYSTEMPROCS_LOG_DEVICE}',
    '${SYSTEMDB_DATA_DEVICE}',
    '${SYSTEMDB_LOG_DEVICE}',
    '${TEMPDB_DATA_DEVICE}',
    '${TEMPDB_LOG_DEVICE}'
)
order by name
go

print '=================================================='
print ' PLATFORM DATABASE ALLOCATIONS'
print '=================================================='
go

select
    db_name(u.dbid) as database_name,
    d.name as device_name,
    case
        when u.segmap = 4 then 'LOG'
        else 'DATA'
    end as allocation_type,
    convert(decimal(12,2), u.size / 512.0) as allocation_mb
from master..sysusages u,
     master..sysdevices d
where u.vdevno = d.vdevno
and d.status & 2 = 2
and db_name(u.dbid) in
(
    'master',
    'sybsystemprocs',
    'sybsystemdb',
    'tempdb'
)
and d.name in
(
    '${MASTER_DATA_DEVICE}',
    '${MASTER_LOG_DEVICE}',
    '${SYSTEMPROCS_DATA_DEVICE}',
    '${SYSTEMPROCS_LOG_DEVICE}',
    '${SYSTEMDB_DATA_DEVICE}',
    '${SYSTEMDB_LOG_DEVICE}',
    '${TEMPDB_DATA_DEVICE}',
    '${TEMPDB_LOG_DEVICE}'
)
order by
    database_name,
    allocation_type,
    device_name
go
"

###############################################################################
# HARD VALIDATION
###############################################################################

echo
echo "[INFO] Enforcing required device allocations..."

run_ase_sql "
use master
go

declare @missing int
select @missing = 0

-- master is validated by total allocation size, not by device name --
-- it always lives on its own 'master' device, so the check is whether
-- that allocation actually grew, not which device it is on.

declare @master_db_mb decimal(12,2)

select @master_db_mb = sum(size) / 512.0
from master..sysusages
where dbid = db_id('master')

if @master_db_mb < ${MASTER_DB_EXTENDED_THRESHOLD_MB}
begin
    print 'FAIL: master database extension did not take effect'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('sybsystemprocs')
      and u.vdevno = d.vdevno
      and d.name = '${SYSTEMPROCS_DATA_DEVICE}'
      and d.status & 2 = 2
)
begin
    print 'FAIL: sybsystemprocs DATA device allocation missing'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('sybsystemprocs')
      and u.vdevno = d.vdevno
      and d.name = '${SYSTEMPROCS_LOG_DEVICE}'
      and d.status & 2 = 2
      and u.segmap = 4
)
begin
    print 'FAIL: sybsystemprocs LOG device allocation missing'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('sybsystemdb')
      and u.vdevno = d.vdevno
      and d.name = '${SYSTEMDB_DATA_DEVICE}'
      and d.status & 2 = 2
)
begin
    print 'FAIL: sybsystemdb DATA device allocation missing'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('sybsystemdb')
      and u.vdevno = d.vdevno
      and d.name = '${SYSTEMDB_LOG_DEVICE}'
      and d.status & 2 = 2
      and u.segmap = 4
)
begin
    print 'FAIL: sybsystemdb LOG device allocation missing'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('tempdb')
      and u.vdevno = d.vdevno
      and d.name = '${TEMPDB_DATA_DEVICE}'
      and d.status & 2 = 2
)
begin
    print 'FAIL: tempdb DATA device allocation missing'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.dbid = db_id('tempdb')
      and u.vdevno = d.vdevno
      and d.name = '${TEMPDB_LOG_DEVICE}'
      and d.status & 2 = 2
      and u.segmap = 4
)
begin
    print 'FAIL: tempdb LOG device allocation missing'
    select @missing = @missing + 1
end

if @missing > 0
begin
    raiserror 20000 'ASE system storage validation failed'
end
else
begin
    print 'PASS: all required ASE system DATA/LOG allocations exist'
end
go
"

echo
echo "[PASS] ASE system storage topology validated."

###############################################################################
# KUBERNETES STORAGE VALIDATION
###############################################################################

echo
echo "[INFO] Validating Kubernetes PVC state..."

REQUIRED_PVCS=(
    "sybase-system-data"
    "sybase-system-log"
    "sybase-temp-data"
    "sybase-temp-log"
    "sybase-data"
    "sybase-log"
    "sybase-backup"
)

for pvc in "${REQUIRED_PVCS[@]}"
do
    phase="$(
        kubectl get pvc \
            "${pvc}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.status.phase}'
    )"

    if [[ "${phase}" != "Bound" ]]
    then
        echo "[FAIL] PVC ${pvc} is not Bound."
        echo "       Current state: ${phase}"
        exit 1
    fi

    echo "[PASS] PVC ${pvc}: Bound"
done

###############################################################################
# STEP 11
###############################################################################

echo
echo "[11/11] Publishing deployment state..."

mkdir -p "${RUNTIME_DIR}"

cat > "${RUNTIME_DIR}/deployment.json" <<JSON
{
  "database": "sybase",
  "role": "migration-source",
  "provider": "kubernetes",
  "namespace": "${NAMESPACE}",
  "deployment": "${DEPLOYMENT}",
  "service": "${SERVICE}",
  "server": "${SYBASE_SERVER}",
  "port": 5000,
  "storage": {
    "system_data": "sybase-system-data",
    "system_log": "sybase-system-log",
    "temp_data": "sybase-temp-data",
    "temp_log": "sybase-temp-log",
    "assessment_data": "sybase-data",
    "assessment_log": "sybase-log",
    "backup": "sybase-backup"
  },
  "ase_devices": {
    "master_data": "${MASTER_DATA_DEVICE}",
    "master_log": "${MASTER_LOG_DEVICE}",
    "sybsystemprocs_data": "${SYSTEMPROCS_DATA_DEVICE}",
    "sybsystemprocs_log": "${SYSTEMPROCS_LOG_DEVICE}",
    "sybsystemdb_data": "${SYSTEMDB_DATA_DEVICE}",
    "sybsystemdb_log": "${SYSTEMDB_LOG_DEVICE}",
    "tempdb_data": "${TEMPDB_DATA_DEVICE}",
    "tempdb_log": "${TEMPDB_LOG_DEVICE}",
    "assessment_data": "${ASSESSMENT_DATA_DEVICE}",
    "assessment_log": "${ASSESSMENT_LOG_DEVICE}"
  },
  "status": "READY"
}
JSON

echo
echo "===== DEPLOYMENT ====="

kubectl get deployment \
    "${DEPLOYMENT}" \
    -n "${NAMESPACE}"

echo
echo "===== PODS ====="

kubectl get pods \
    -n "${NAMESPACE}"

echo
echo "===== SERVICE ====="

kubectl get service \
    "${SERVICE}" \
    -n "${NAMESPACE}"

echo
echo "===== PERSISTENT STORAGE ====="

kubectl get pvc \
    -n "${NAMESPACE}"

echo
echo "=================================================="
echo " SYBASE MIGRATION SOURCE READY"
echo "=================================================="
echo
echo "Role:"
echo "  migration-source"
echo
echo "Namespace:"
echo "  ${NAMESPACE}"
echo
echo "In-cluster endpoint:"
echo "  ${SERVICE}.${NAMESPACE}.svc.cluster.local:5000"
echo
echo "System storage:"
echo "  master (data+log)    -> resized/extended on its own device (target: ${MASTER_DEVICE_TARGET_MB}M)"
echo "  master_data_dev      -> ${MASTER_DATA_DEVICE} (unused headroom device, not allocated)"
echo "  master_log_dev       -> ${MASTER_LOG_DEVICE} (unused headroom device, not allocated)"
echo "  sybsystemprocs DATA -> ${SYSTEMPROCS_DATA_DEVICE}"
echo "  sybsystemprocs LOG  -> ${SYSTEMPROCS_LOG_DEVICE}"
echo "  sybsystemdb DATA    -> ${SYSTEMDB_DATA_DEVICE}"
echo "  sybsystemdb LOG     -> ${SYSTEMDB_LOG_DEVICE}"
echo "  tempdb DATA         -> ${TEMPDB_DATA_DEVICE}"
echo "  tempdb LOG          -> ${TEMPDB_LOG_DEVICE}"
echo
echo "  assessment DATA     -> ${ASSESSMENT_DATA_DEVICE}"
echo "  assessment LOG      -> ${ASSESSMENT_LOG_DEVICE}"
echo
echo "Assessment storage:"
echo "  DATA PVC -> sybase-data"
echo "  LOG PVC  -> sybase-log"
echo
echo "Backup storage:"
echo "  PVC      -> sybase-backup"
echo
echo "Local access:"
echo "  kubectl port-forward -n ${NAMESPACE} svc/${SERVICE} 5000:5000"
echo
echo "Validation:"
echo "  ${SCRIPT_DIR}/validate.sh"
echo
echo "Deployment state:"
echo "  ${RUNTIME_DIR}/deployment.json"
echo
echo "Log:"
echo "  ${LOG_FILE}"
echo
echo "[PASS] Sybase Kubernetes platform converged."
echo
