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
NERDCTL="/usr/local/bin/nerdctl"

IMAGE_URI_FILE="${SCRIPT_DIR}/image-uri"

###############################################################################
# SCOPE
###############################################################################

if [[ -z "${SCOPE:-}" ]]; then
    echo "[ERROR] SCOPE is required."
    echo
    echo "Examples:"
    echo "  SCOPE=kubernetes $0"
    echo "  SCOPE=gcp        $0"
    exit 1
fi

source "${ROOT_DIR}/shared/env/resolve_scope.sh"

echo
echo "=================================================="
echo " MYSQL KUBERNETES WORKLOAD IMAGE BUILD"
echo "=================================================="

echo "[INFO] Scope        : ${SCOPE}"
echo "[INFO] Platform     : ${PLATFORM_TYPE}"
echo "[INFO] Kubernetes   : ${KUBE_CONTEXT:-<none>}"
echo "[INFO] Image        : ${IMAGE}"

###############################################################################
# LOCAL DOCKER IMAGE
###############################################################################

get_local_image_id() {
    docker image inspect \
        "${LOCAL_IMAGE}" \
        --format '{{.Id}}' \
        2>/dev/null
}

build_local_image() {
    echo
    echo "=================================================="
    echo " BUILD LOCAL WORKLOAD IMAGE"
    echo "=================================================="

    command -v docker >/dev/null 2>&1 || {
        echo "[ERROR] docker is required to build the local workload image."
        exit 1
    }

    echo "[INFO] Building:"
    echo "       ${LOCAL_IMAGE}"

    docker build \
        --tag "${LOCAL_IMAGE}" \
        "${SCRIPT_DIR}"

    LOCAL_IMAGE_ID="$(get_local_image_id)"

    if [[ -z "${LOCAL_IMAGE_ID}" ]]; then
        echo "[ERROR] Unable to determine local Docker image ID."
        exit 1
    fi

    echo
    echo "[OK] Local workload image built"
    echo "[OK] Image ID: ${LOCAL_IMAGE_ID}"
}

###############################################################################
# KUBERNETES NODE DISCOVERY
###############################################################################

get_kubernetes_nodes() {
    kubectl \
        --context "${KUBE_CONTEXT}" \
        get nodes \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
}

###############################################################################

# MINIKUBE
###############################################################################

minikube_has_image() {
    minikube image ls 2>/dev/null \
        | grep -Fq "${LOCAL_IMAGE}"
}

load_image_into_minikube() {
    echo
    echo "=================================================="
    echo " LOAD IMAGE INTO MINIKUBE"
    echo "=================================================="

    command -v minikube >/dev/null 2>&1 || {
        echo "[ERROR] Minikube CLI is required for SCOPE=kubernetes."
        exit 1
    }

    if minikube_has_image; then
        echo "[OK] ${LOCAL_IMAGE} already available in Minikube."
    else
        echo "[INFO] Loading ${LOCAL_IMAGE} into Minikube..."

        minikube image load "${LOCAL_IMAGE}"

        echo "[OK] ${LOCAL_IMAGE} loaded into Minikube."
    fi

    if ! minikube_has_image; then
        echo "[ERROR] Image verification failed in Minikube:"
        echo "        ${LOCAL_IMAGE}"
        exit 1
    fi

    echo "[OK] Minikube image verified."
}

###############################################################################
# IMAGE REFERENCE
###############################################################################

persist_local_image_reference() {
    printf '%s\n' "${LOCAL_IMAGE}" > "${IMAGE_URI_FILE}"

    echo
    echo "[OK] Local image reference persisted:"
    echo "     ${IMAGE_URI_FILE}"
    echo "     ${LOCAL_IMAGE}"
}

###############################################################################
# SCOPE DISPATCH
###############################################################################

build_local_image

case "${SCOPE}" in
    kubernetes)
        if [[ "${KUBE_CONTEXT}" == "minikube" ]] || \
           [[ "${KUBE_CONTEXT}" == minikube-* ]]
        then
            load_image_into_minikube
        else
            echo "[ERROR] SCOPE=kubernetes requires a Minikube context."
            echo "        Resolved context: ${KUBE_CONTEXT}"
            exit 1
        fi
        ;;

    docker)
        echo
        echo "=================================================="
        echo " DOCKER SCOPE"
        echo "=================================================="
        echo "[OK] Local Docker image is available:"
        echo "     ${LOCAL_IMAGE}"
        ;;

    aws|azure|gcp)
        echo
        echo "=================================================="
        echo " CLOUD SCOPE"
        echo "=================================================="
        echo "[INFO] Scope ${SCOPE} uses the existing cloud image mechanism."
        echo "[INFO] No local Kubernetes runtime image loading performed."
        ;;

    *)
        echo "[ERROR] Unsupported scope: ${SCOPE}"
        exit 1
        ;;
esac

persist_local_image_reference

echo
echo "=================================================="
echo " MYSQL WORKLOAD IMAGE PREPARATION COMPLETE"
echo "=================================================="
echo "[OK] Scope : ${SCOPE}"
echo "[OK] Image : $(cat "${IMAGE_URI_FILE}")"
