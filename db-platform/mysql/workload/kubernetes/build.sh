#!/usr/bin/env bash

set -Eeuo pipefail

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

IMAGE="mysql-sysbench-workload"
LOCAL_TAG="${MYSQL_WORKLOAD_LOCAL_TAG:-local}"
LOCAL_IMAGE="${IMAGE}:${LOCAL_TAG}"
LOCAL_RUNTIME_IMAGE="docker.io/library/${LOCAL_IMAGE}"
CONTAINERD_NAMESPACE="k8s.io"

###############################################################################
# SCOPE
###############################################################################

if [[ -z "${SCOPE:-}" ]]; then
    echo "[ERROR] SCOPE is required." >&2
    echo "        Example: SCOPE=kubernetes $0" >&2
    exit 1
fi

source "${ROOT_DIR}/shared/env/resolve_scope.sh"

###############################################################################
# TEMPORARY ARCHIVE CLEANUP
###############################################################################

BUILD_TMP_DIR=""
LOCAL_IMAGE_ARCHIVE=""
cleanup() {
    if [[ -n "${BUILD_TMP_DIR}" && -d "${BUILD_TMP_DIR}" ]]; then
        rm -rf -- "${BUILD_TMP_DIR}"
    fi
}
trap cleanup EXIT

###############################################################################
# PODMAN IMAGE BUILD
###############################################################################

build_local_image() {
    echo
    echo "=================================================="
    echo " BUILD LOCAL MYSQL WORKLOAD IMAGE WITH PODMAN"
    echo "=================================================="

    command -v podman >/dev/null 2>&1 || {
        echo "[ERROR] Podman is required in the containerd edition to build the local workload image." >&2
        exit 1
    }
    command -v sudo >/dev/null 2>&1 || {
        echo "[ERROR] sudo is required to use the configured rootful Podman image store." >&2
        exit 1
    }
    sudo -n true >/dev/null 2>&1 || {
        echo "[ERROR] Non-interactive sudo is required for rootful Podman and K3s image import." >&2
        exit 1
    }

    sudo -n podman info >/dev/null || {
        echo "[ERROR] Rootful Podman is not operational." >&2
        exit 1
    }

    echo "[INFO] Building ${LOCAL_RUNTIME_IMAGE} from ${SCRIPT_DIR}/Dockerfile"
    sudo -n podman build \
        --tag "${LOCAL_RUNTIME_IMAGE}" \
        --file "${SCRIPT_DIR}/Dockerfile" \
        "${SCRIPT_DIR}"

    local image_id
    image_id="$(sudo -n podman image inspect "${LOCAL_RUNTIME_IMAGE}" --format '{{.Id}}')"
    [[ -n "${image_id}" ]] || {
        echo "[ERROR] Podman built the image but returned no image ID." >&2
        exit 1
    }

    echo "[OK] Podman image built: ${LOCAL_RUNTIME_IMAGE}"
    echo "[OK] Image ID: ${image_id}"
}

export_local_image_archive() {
    BUILD_TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/mysql-sysbench-image.XXXXXXXX")"
    LOCAL_IMAGE_ARCHIVE="${BUILD_TMP_DIR}/mysql-sysbench-workload.oci.tar"

    echo
    echo "[INFO] Exporting OCI archive for the selected Kubernetes runtime..."
    sudo -n podman save \
        --format oci-archive \
        --output "${LOCAL_IMAGE_ARCHIVE}" \
        "${LOCAL_RUNTIME_IMAGE}"

    [[ -s "${LOCAL_IMAGE_ARCHIVE}" ]] || {
        echo "[ERROR] Podman did not create a non-empty OCI image archive." >&2
        exit 1
    }
    chmod 0644 "${LOCAL_IMAGE_ARCHIVE}"
}

###############################################################################
# K3S / CONTAINERD IMPORT
###############################################################################

load_image_into_k3s() {
    local archive="$1"

    command -v k3s >/dev/null 2>&1 || {
        echo "[ERROR] k3s is required for the selected local Kubernetes context: ${KUBE_CONTEXT}" >&2
        exit 1
    }

    echo
    echo "=================================================="
    echo " IMPORT OCI IMAGE INTO K3S CONTAINERD"
    echo "=================================================="
    echo "[INFO] Namespace: ${CONTAINERD_NAMESPACE}"
    echo "[INFO] Image: ${LOCAL_RUNTIME_IMAGE}"

    sudo -n k3s ctr -n "${CONTAINERD_NAMESPACE}" images import "${archive}"

    sudo -n k3s ctr -n "${CONTAINERD_NAMESPACE}" images ls -q \
        | grep -Fxq "${LOCAL_RUNTIME_IMAGE}" || {
        echo "[ERROR] K3s containerd image verification failed:" >&2
        echo "        ${LOCAL_RUNTIME_IMAGE}" >&2
        exit 1
    }

    echo "[OK] Image imported and verified in K3s containerd."
}

###############################################################################
# MINIKUBE IMPORT
###############################################################################

load_image_into_minikube() {
    local archive="$1"

    command -v minikube >/dev/null 2>&1 || {
        echo "[ERROR] Minikube CLI is required for the selected context: ${KUBE_CONTEXT}" >&2
        exit 1
    }

    echo
    echo "=================================================="
    echo " LOAD OCI IMAGE ARCHIVE INTO MINIKUBE"
    echo "=================================================="
    minikube image load "${archive}" -p "${KUBE_CONTEXT}" --overwrite

    minikube image ls -p "${KUBE_CONTEXT}" 2>/dev/null \
        | grep -Fq "${LOCAL_IMAGE}" || {
        echo "[ERROR] Minikube image verification failed: ${LOCAL_IMAGE}" >&2
        exit 1
    }

    echo "[OK] Image loaded and verified in Minikube."
}

###############################################################################
# MAIN DISPATCH
###############################################################################

echo
echo "=================================================="
echo " MYSQL KUBERNETES WORKLOAD IMAGE PREPARATION"
echo "=================================================="
echo "[INFO] Scope      : ${SCOPE}"
echo "[INFO] Platform   : ${PLATFORM_TYPE}"
echo "[INFO] Context    : ${KUBE_CONTEXT:-<none>}"
echo "[INFO] Image      : ${LOCAL_RUNTIME_IMAGE}"

case "${SCOPE}" in
    kubernetes)
        build_local_image
        export_local_image_archive

        case "${KUBE_CONTEXT}" in
            k3s|k3s-*)
                load_image_into_k3s "${LOCAL_IMAGE_ARCHIVE}"
                ;;
            minikube|minikube-*)
                load_image_into_minikube "${LOCAL_IMAGE_ARCHIVE}"
                ;;
            *)
                echo "[ERROR] Unsupported local Kubernetes context: ${KUBE_CONTEXT}" >&2
                echo "        Supported contexts: k3s, minikube, minikube-*" >&2
                exit 1
                ;;
        esac
        ;;

    aws|azure|gcp)
        echo "[INFO] Cloud scope ${SCOPE} uses the configured cloud image reference."
        echo "[INFO] Local Podman build/import is not performed for cloud scopes."
        ;;

    docker)
        echo "[ERROR] The containerd-edition Kubernetes builder does not handle Docker scope." >&2
        echo "        Docker workloads must use the separate Docker edition entry point." >&2
        exit 1
        ;;

    *)
        echo "[ERROR] Unsupported scope: ${SCOPE}" >&2
        exit 1
        ;;
esac

echo
echo "=================================================="
echo " MYSQL WORKLOAD IMAGE PREPARATION COMPLETE"
echo "=================================================="
echo "[OK] Scope : ${SCOPE}"
echo "[OK] Image : ${LOCAL_IMAGE}"
