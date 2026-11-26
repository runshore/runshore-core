#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

IMAGE="mongodb-ycsb-workload"
LOCAL_TAG="${MONGODB_WORKLOAD_LOCAL_TAG:-local}"
LOCAL_IMAGE="${IMAGE}:${LOCAL_TAG}"

if [[ -z "${SCOPE:-}" ]]; then
    SCOPE="$(
        python3 - "${ROOT_DIR}/runtime/state/scope.json" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        print(json.load(handle).get("provider", "docker"))
except Exception:
    print("docker")
PY
    )"
fi

echo
echo "=================================================="
echo " MONGODB YCSB KUBERNETES WORKLOAD BUILD"
echo "=================================================="
echo
echo "[INFO] Scope : ${SCOPE}"
echo "[INFO] Image : ${LOCAL_IMAGE}"
echo

command -v docker >/dev/null 2>&1 || {
    echo "STATUS: ERROR"
    echo "[ERROR] docker is required."
    exit 1
}

docker build \
    --tag "${LOCAL_IMAGE}" \
    --file "${SCRIPT_DIR}/Dockerfile" \
    "${ROOT_DIR}"

docker image inspect "${LOCAL_IMAGE}" >/dev/null 2>&1 || {
    echo "STATUS: ERROR"
    echo "[ERROR] Built image could not be verified:"
    echo "        ${LOCAL_IMAGE}"
    exit 1
}

echo "[OK] Local MongoDB YCSB workload image built:"
echo "     ${LOCAL_IMAGE}"

###############################################################################
# KUBERNETES CONTEXT
###############################################################################

SCOPE="${SCOPE}" source "${ROOT_DIR}/shared/env/resolve_scope.sh"

[[ -n "${KUBE_CONTEXT:-}" ]] || {
    echo "STATUS: ERROR"
    echo "[ERROR] No Kubernetes context resolved for SCOPE=${SCOPE}."
    exit 1
}

echo "[INFO] Kubernetes context: ${KUBE_CONTEXT}"

###############################################################################
# IMAGE VERIFICATION
#
# Kubernetes uses containerd. Verify the image through CRI rather than
# assuming a particular node-side client is installed.
###############################################################################

###############################################################################
# IMPORT IMAGE
#
# Preferred runtime client:
#   /usr/local/bin/nerdctl
#
# Fallback:
#   /usr/bin/ctr
#
# Both import into the Kubernetes containerd namespace.
###############################################################################

###############################################################################
# LOCAL KUBERNETES IMAGE DISTRIBUTION
#
# Only schedulable Linux nodes are targeted.
#
# Nodes carrying a NoSchedule taint are intentionally excluded. This prevents
# the workload image from being needlessly distributed to control-plane nodes.
###############################################################################

###############################################################################
# SCOPE DISPATCH
###############################################################################

case "${SCOPE}" in

    kubernetes)
        if [[ "${KUBE_CONTEXT}" != minikube &&
              "${KUBE_CONTEXT}" != minikube-* ]]
        then
            echo "STATUS: ERROR"
            echo "[ERROR] SCOPE=kubernetes requires a Minikube context."
            echo "        Context: ${KUBE_CONTEXT}"
            exit 1
        fi

        command -v minikube >/dev/null 2>&1 || {
            echo "STATUS: ERROR"
            echo "[ERROR] minikube is required for SCOPE=kubernetes."
            exit 1
        }

        minikube image load "${LOCAL_IMAGE}"

        minikube image ls |
            grep -Fq "${LOCAL_IMAGE}" || {
            echo "STATUS: ERROR"
            echo "[ERROR] Minikube image verification failed:"
            echo "        ${LOCAL_IMAGE}"
            exit 1
        }

        echo "[OK] Minikube image verified"
        ;;

    aws|azure|gcp)
        echo "[INFO] Cloud scope: ${SCOPE}"
        echo "[INFO] Local image distribution is not performed."
        echo "[INFO] Cloud Kubernetes must use a registry image."
        ;;

    *)
        echo "STATUS: ERROR"
        echo "[ERROR] Unsupported scope: ${SCOPE}"
        exit 1
        ;;
esac

echo
echo "=================================================="
echo " MONGODB YCSB WORKLOAD BUILD COMPLETE"
echo "=================================================="
echo "[OK] Image: ${LOCAL_IMAGE}"
