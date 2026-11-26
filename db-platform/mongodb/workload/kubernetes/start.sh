#!/usr/bin/env bash

set -Eeuo pipefail
# dbplat-workload-timer: set the deadline (stops by itself after WORKLOAD_MAX_MINUTES)
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" arm mongodb kubernetes || true

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

NAMESPACE="mongodb"
POD_NAME="mongodb-ycsb-workload"
LOCAL_IMAGE="mongodb-ycsb-workload:local"
WORKLOAD_MANIFEST="${SCRIPT_DIR}/workload.yaml"
IMAGE_URI_FILE="${SCRIPT_DIR}/image-uri"

detect_scope() {
    if [[ -n "${SCOPE:-}" ]]; then
        printf '%s\n' "${SCOPE}"
        return
    fi

    python3 - "${ROOT_DIR}/runtime/state/scope.json" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        print(json.load(handle).get("provider", "docker"))
except Exception:
    print("docker")
PY
}

resolve_kubernetes_context() {
    local scope="$1"

    command -v kubectl >/dev/null 2>&1 || {
        echo "STATUS: ERROR"
        echo "[ERROR] kubectl is required."
        exit 1
    }

    SCOPE="${scope}" source "${ROOT_DIR}/shared/env/resolve_scope.sh"

    [[ -n "${KUBE_CONTEXT:-}" ]] || {
        echo "STATUS: ERROR"
        echo "[ERROR] No Kubernetes context resolved for SCOPE=${scope}."
        exit 1
    }

    export KUBE_CONTEXT
}

kubectl_scoped() {
    kubectl --context "${KUBE_CONTEXT}" "$@"
}

select_workload_image() {
    local scope="$1"

    case "${scope}" in
        vm|kubernetes)
            printf '%s\n' "${LOCAL_IMAGE}"
            ;;

        aws|azure|gcp)
            if [[ -n "${MONGODB_WORKLOAD_IMAGE_URI:-}" ]]; then
                printf '%s\n' "${MONGODB_WORKLOAD_IMAGE_URI}"
                return
            fi

            [[ -f "${IMAGE_URI_FILE}" ]] || {
                echo "[ERROR] MongoDB Kubernetes image URI not found:"
                echo "        ${IMAGE_URI_FILE}" >&2
                exit 1
            }

            local image
            image="$(cat "${IMAGE_URI_FILE}")"

            [[ -n "${image}" ]] || {
                echo "[ERROR] MongoDB Kubernetes image URI is empty." >&2
                exit 1
            }

            printf '%s\n' "${image}"
            ;;

        *)
            echo "[ERROR] Unsupported scope: ${scope}" >&2
            exit 1
            ;;
    esac
}

render_workload_manifest() {
    local source_manifest="$1"
    local output_manifest="$2"
    local image="$3"

    awk \
        -v image="${image}" '
        BEGIN { replaced = 0 }

        /^[[:space:]]*image:[[:space:]]*/ && replaced == 0 {
            match($0, /^[[:space:]]*/)
            indentation = substr($0, RSTART, RLENGTH)
            print indentation "image: " image
            replaced = 1
            next
        }

        { print }
        ' \
        "${source_manifest}" > "${output_manifest}"

    grep -qF "image: ${image}" "${output_manifest}" || {
        echo "[ERROR] Failed to render workload image:"
        echo "        ${image}"
        exit 1
    }
}

CURRENT_SCOPE="$(detect_scope)"
resolve_kubernetes_context "${CURRENT_SCOPE}"

echo
echo "=================================================="
echo " MONGODB YCSB KUBERNETES WORKLOAD"
echo "=================================================="
echo
echo "Scope      : ${CURRENT_SCOPE}"
echo "Kubernetes : ${KUBE_CONTEXT}"
echo "Namespace  : ${NAMESPACE}"
echo "Pod        : ${POD_NAME}"
echo

[[ -f "${WORKLOAD_MANIFEST}" ]] || {
    echo "STATUS: ERROR"
    echo "[ERROR] Workload manifest not found:"
    echo "        ${WORKLOAD_MANIFEST}"
    exit 1
}

WORKLOAD_IMAGE="$(select_workload_image "${CURRENT_SCOPE}")"

echo "[INFO] Workload image: ${WORKLOAD_IMAGE}"

if [[ "${CURRENT_SCOPE}" == "kubernetes" ]]; then
    "${SCRIPT_DIR}/build.sh" >/dev/null
fi

TEMP_MANIFEST="$(
    mktemp "${TMPDIR:-/tmp}/mongodb-ycsb-workload.XXXXXXXXXX"
)"

cleanup() {
    rm -f "${TEMP_MANIFEST}" 2>/dev/null || true
}

trap cleanup EXIT

render_workload_manifest \
    "${WORKLOAD_MANIFEST}" \
    "${TEMP_MANIFEST}" \
    "${WORKLOAD_IMAGE}"

if kubectl_scoped get pod "${POD_NAME}" \
    -n "${NAMESPACE}" >/dev/null 2>&1
then
    phase="$(
        kubectl_scoped get pod "${POD_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.status.phase}' \
            2>/dev/null || echo "Unknown"
    )"

    deletion_timestamp="$(
        kubectl_scoped get pod "${POD_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.metadata.deletionTimestamp}' \
            2>/dev/null || true
    )"

    if [[ -z "${deletion_timestamp}" && "${phase}" == "Running" ]]; then
        echo "[OK] MongoDB YCSB workload already running."
        # dbplat-workload-degraded: a repeated START reports the real state (status.sh), never a blind RUNNING
        _dbplat_st="$(bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/status.sh" 2>/dev/null || true)"
        grep -E '^(STATUS|PID|\[WARN\])' <<< "${_dbplat_st}" || echo "STATUS: RUNNING"
        exit 0
    fi

    echo "[INFO] Removing stale/non-running MongoDB workload Pod..."

    kubectl_scoped delete pod "${POD_NAME}" \
        -n "${NAMESPACE}" \
        --wait=true \
        --timeout=60s \
        >/dev/null 2>&1 || true
fi

echo "[INFO] Applying MongoDB YCSB workload Pod..."

kubectl_scoped apply \
    -f "${TEMP_MANIFEST}" \
    -n "${NAMESPACE}"

echo "[INFO] Waiting for workload Pod..."

if ! kubectl_scoped wait \
    --for=condition=Ready \
    "pod/${POD_NAME}" \
    -n "${NAMESPACE}" \
    --timeout=180s
then
    echo "STATUS: ERROR"
    echo "[ERROR] MongoDB YCSB workload Pod failed to become Ready."

    kubectl_scoped get pod "${POD_NAME}" \
        -n "${NAMESPACE}" \
        -o wide || true

    echo
    echo "[ERROR] Workload Pod events:"

    kubectl_scoped describe pod "${POD_NAME}" \
        -n "${NAMESPACE}" |
        sed -n '/Events:/,$p' || true

    echo
    echo "[ERROR] Workload logs:"

    kubectl_scoped logs \
        -n "${NAMESPACE}" \
        "${POD_NAME}" \
        --tail=100 || true

    exit 1
fi

echo "[OK] MongoDB YCSB workload Pod is Running."
echo "STATUS: RUNNING"
