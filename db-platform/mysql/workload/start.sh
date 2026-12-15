#!/usr/bin/env bash
set -Eeuo pipefail
# dbplat-workload-timer: set the deadline (stops by itself after WORKLOAD_MAX_MINUTES)
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/platform/lib/workload_timer.sh" arm mysql || true
###############################################################################
# MYSQL SYSBENCH WORKLOAD START
#
# Purpose:
#   Start the MySQL assessment workload in the selected platform scope.
#
# Architecture:
#
#   Docker scope: rejected (fail closed) - not part of the containerd edition.
#
#   Kubernetes family scopes
#     -> local/cloud Kubernetes workload implementation below
#
# The top-level script owns scope selection only.
# Scope-specific workload implementations own their runtime lifecycle.
#
# This keeps Docker and Kubernetes implementations consistent while avoiding
# duplicate workload logic.
###############################################################################
SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"
ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../.." && pwd
)"
DB_NAME="assessmentdb"
CURRENT_SCOPE=""
KUBE_CONTEXT=""
PLATFORM_TYPE=""
RENDERED_MANIFEST=""
###############################################################################
# CLEANUP
###############################################################################
cleanup() {
    if [[ -n "${RENDERED_MANIFEST:-}" ]]; then
        rm -f -- "${RENDERED_MANIFEST}" 2>/dev/null || true
        RENDERED_MANIFEST=""
    fi
}
trap cleanup EXIT
###############################################################################
# SCOPE DISCOVERY
#
# The selected execution scope is persisted by the platform in:
#
#   runtime/state/scope.json
#
# We deliberately use that persisted scope rather than silently overriding it
# from an environment variable. This keeps workload execution consistent with
# the platform's selected execution scope.
###############################################################################
detect_scope() {
    local scope_file="${ROOT_DIR}/runtime/state/scope.json"
    if [[ -f "${scope_file}" ]]; then
        python3 - "${scope_file}" <<'PY'
import json
import sys
try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        print(json.load(handle).get("provider", "unset"))
except Exception:
    print("unset")
PY
    else
        echo "unset"
    fi
}
is_kubernetes_family_scope() {
    case "$1" in
        kubernetes|aws|azure|gcp)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}
###############################################################################
# KUBERNETES CONTEXT RESOLUTION
###############################################################################
resolve_kubernetes_context() {
    local scope="$1"
    SCOPE="${scope}" source "${ROOT_DIR}/shared/env/resolve_scope.sh"
    KUBE_CONTEXT="${KUBE_CONTEXT:-}"
    PLATFORM_TYPE="${PLATFORM_TYPE:-}"
    if [[ -z "${KUBE_CONTEXT}" ]]; then
        echo "STATUS: ERROR"
        echo "[ERROR] No Kubernetes context resolved for SCOPE=${scope}." >&2
        exit 1
    fi
    export KUBE_CONTEXT
    export PLATFORM_TYPE
    echo "[INFO] Scope        : ${scope}" >&2
    echo "[INFO] Platform     : ${PLATFORM_TYPE}" >&2
    echo "[INFO] Kubernetes   : ${KUBE_CONTEXT}" >&2
}
kubectl_scoped() {
    kubectl --context "${KUBE_CONTEXT}" "$@"
}
###############################################################################
# ASSESSMENT DATABASE PREREQUISITE
###############################################################################
ensure_assessment_database() {
    local namespace="mysql"
    local secret_name="pxc-db-secrets"
    local pod_name="pxc-db-pxc-0"
    local root_password

    echo "[INFO] Ensuring MySQL assessment database exists..."

    kubectl_scoped get pod "${pod_name}" -n "${namespace}" >/dev/null 2>&1 || {
        echo "STATUS: ERROR"
        echo "[ERROR] MySQL PXC primary Pod not found: ${pod_name}" >&2
        exit 1
    }

    kubectl_scoped wait \
        --for=condition=Ready \
        "pod/${pod_name}" \
        -n "${namespace}" \
        --timeout=120s >/dev/null

    root_password="$(
        kubectl_scoped get secret "${secret_name}" \
            -n "${namespace}" \
            -o jsonpath='{.data.root}' |
        base64 -d
    )"

    [[ -n "${root_password}" ]] || {
        echo "STATUS: ERROR"
        echo "[ERROR] MySQL root password is empty." >&2
        exit 1
    }

    # dbplat-disk-check: a PXC node may be restarting (e.g. after a full disk):
    # wait for its database container to answer instead of failing at once
    local _try
    for _try in $(seq 1 18); do
        kubectl_scoped exec -n "${namespace}" "${pod_name}" -- true >/dev/null 2>&1 && break
        [[ "${_try}" -eq 1 ]] && echo "[INFO] Waiting for ${pod_name} to answer (restarting?)..."
        sleep 10
    done

    kubectl_scoped exec \
        -n "${namespace}" \
        "${pod_name}" -- \
        env \
            MYSQL_ROOT_PASSWORD="${root_password}" \
            MYSQL_ASSESSMENT_DATABASE="${DB_NAME}" \
            sh -c '
                mysql \
                    -uroot \
                    -p"${MYSQL_ROOT_PASSWORD}" \
                    -e "CREATE DATABASE IF NOT EXISTS \`${MYSQL_ASSESSMENT_DATABASE}\`;"
            '

    echo "[OK] MySQL assessment database available: ${DB_NAME}"
}

###############################################################################
# LOCAL KUBERNETES IMAGE DISTRIBUTION
###############################################################################

k3s_has_local_image() {
    local image="$1"
    local runtime_image="docker.io/library/${image}"

    sudo -n k3s ctr -n k8s.io images ls -q 2>/dev/null \
        | grep -Fxq "${runtime_image}"
}

minikube_has_local_image() {
    local image="$1"

    minikube image ls 2>/dev/null | grep -Fq "${image}"
}

ensure_local_image_on_workers() {
    local image="$1"
    local workers
    local worker_count

    workers="$(
        kubectl_scoped get nodes \
            --selector='kubernetes.io/os=linux' \
            -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' |
        sed '/^$/d'
    )"

    [[ -n "${workers}" ]] || {
        echo "STATUS: ERROR"
        echo "[ERROR] No Linux Kubernetes worker nodes discovered." >&2
        exit 1
    }

    worker_count="$(grep -c . <<< "${workers}")"

    echo "[INFO] Ensuring local workload image is available in the Kubernetes runtime..."
    echo "[INFO] Kubernetes context: ${KUBE_CONTEXT}"
    echo "[INFO] Image: ${image}"

    case "${KUBE_CONTEXT}" in
        k3s|k3s-*)
            # This RunShore Lima deployment uses a single-node K3s cluster.
            # The backend executes this script inside the Lima guest, so the
            # guest's own k3s ctr imports directly into the node's containerd.
            # Do not try to call host-side limactl from inside the guest.
            if [[ "${worker_count}" -ne 1 ]]; then
                echo "STATUS: ERROR"
                echo "[ERROR] Local K3s image distribution currently requires exactly one Linux node." >&2
                echo "        Discovered ${worker_count} nodes; refusing an incomplete multi-node import." >&2
                exit 1
            fi

            command -v k3s >/dev/null 2>&1 || {
                echo "STATUS: ERROR"
                echo "[ERROR] k3s is required to import the workload image into containerd." >&2
                exit 1
            }
            command -v sudo >/dev/null 2>&1 || {
                echo "STATUS: ERROR"
                echo "[ERROR] sudo is required for the K3s containerd image import." >&2
                exit 1
            }
            sudo -n true >/dev/null 2>&1 || {
                echo "STATUS: ERROR"
                echo "[ERROR] Non-interactive sudo is required for K3s image import." >&2
                exit 1
            }

            if ! k3s_has_local_image "${image}"; then
                echo "[INFO] K3s containerd image is missing; building and importing it..."
                SCOPE="${CURRENT_SCOPE}" "${SCRIPT_DIR}/kubernetes/build.sh" || {
                    echo "STATUS: ERROR"
                    echo "[ERROR] Podman build or K3s containerd import failed: ${image}" >&2
                    exit 1
                }
            else
                echo "[OK] K3s containerd already contains ${image}."
            fi

            if ! k3s_has_local_image "${image}"; then
                echo "STATUS: ERROR"
                echo "[ERROR] Image was not found in K3s containerd after preparation:" >&2
                echo "        docker.io/library/${image}" >&2
                exit 1
            fi
            echo "[OK] K3s containerd image verified: docker.io/library/${image}"
            ;;

        minikube|minikube-*)
            command -v minikube >/dev/null 2>&1 || {
                echo "STATUS: ERROR"
                echo "[ERROR] Minikube CLI is required for this Kubernetes context." >&2
                exit 1
            }

            if ! minikube_has_local_image "${image}"; then
                echo "[INFO] Minikube image is missing; building and loading an OCI archive..."
                SCOPE="${CURRENT_SCOPE}" "${SCRIPT_DIR}/kubernetes/build.sh" || {
                    echo "STATUS: ERROR"
                    echo "[ERROR] Podman build or Minikube image load failed: ${image}" >&2
                    exit 1
                }
            else
                echo "[OK] Minikube already contains ${image}."
            fi

            if ! minikube_has_local_image "${image}"; then
                echo "STATUS: ERROR"
                echo "[ERROR] Image was not found in Minikube after preparation: ${image}" >&2
                exit 1
            fi
            echo "[OK] Minikube image verified: ${image}"
            ;;

        *)
            echo "STATUS: ERROR"
            echo "[ERROR] Unsupported local Kubernetes image-import context: ${KUBE_CONTEXT}" >&2
            echo "        Supported contexts: k3s, minikube, minikube-*" >&2
            exit 1
            ;;
    esac
}

###############################################################################
# WORKLOAD IMAGE SELECTION
###############################################################################
select_workload_image() {
    local scope="$1"
    local image_uri_file="${SCRIPT_DIR}/kubernetes/image-uri"
    if [[ "${scope}" == "kubernetes" ]]; then
        echo "mysql-sysbench-workload:local"
        return
    fi
    [[ -f "${image_uri_file}" ]] || {
        echo "STATUS: ERROR"
        echo "[ERROR] Kubernetes workload image URI file not found:"
        echo "        ${image_uri_file}" >&2
        exit 1
    }
    local image
    image="$(cat "${image_uri_file}")"

    [[ -n "${image}" ]] || {
        echo "STATUS: ERROR"
        echo "[ERROR] Kubernetes workload image URI is empty." >&2
        exit 1
    }

    echo "${image}"
}

###############################################################################
# MANIFEST RENDERING
###############################################################################

render_workload_manifest() {
    local source_manifest="$1"
    local output_manifest="$2"
    local image="$3"

    awk \
        -v image="${image}" '
        BEGIN {
            replaced = 0
        }

        /^[[:space:]]*image:[[:space:]]*/ && replaced == 0 {
            match($0, /^[[:space:]]*/)
            indentation = substr($0, RSTART, RLENGTH)
            print indentation "image: " image
            replaced = 1
            next
        }

        {
            print
        }
        ' \
        "${source_manifest}" > "${output_manifest}"

    grep -qE "^[[:space:]]*image:[[:space:]]+${image//\//\\/}" \
        "${output_manifest}" || {
        echo "STATUS: ERROR"
        echo "[ERROR] Failed to render workload image:"
        echo "        ${image}" >&2
        exit 1
    }
}

###############################################################################
# KUBERNETES WORKLOAD START
###############################################################################

# dbplat-mysql-workload-live
source "${SCRIPT_DIR}/kubernetes/liveness.sh"

start_kubernetes_workload() {
    local namespace="mysql"
    local pod_name="mysql-sysbench-workload"
    local workload_manifest="${SCRIPT_DIR}/kubernetes/workload.yaml"
    local workload_image

    resolve_kubernetes_context "${CURRENT_SCOPE}"

    [[ -f "${workload_manifest}" ]] || {
        echo "STATUS: ERROR"
        echo "[ERROR] Workload manifest not found:"
        echo "        ${workload_manifest}" >&2
        exit 1
    }

    workload_image="$(select_workload_image "${CURRENT_SCOPE}")"

    echo "[INFO] Workload image: ${workload_image}"

    if [[ "${CURRENT_SCOPE}" == "kubernetes" ]]; then
        ensure_local_image_on_workers "${workload_image}"
    fi

    # dbplat-workload-truth: never start (or report) a workload MySQL cannot serve
    local _ha_ready
    _ha_ready="$(kubectl_scoped get endpoints pxc-db-haproxy -n "${namespace}" -o jsonpath='{.subsets[*].addresses[*].ip}' 2>/dev/null || true)"
    if [[ -z "${_ha_ready}" ]]; then
        echo "STATUS: ERROR"
        echo "[ERROR] MySQL is not accepting connections: HAProxy (pxc-db-haproxy) has no ready pods."
        echo "        A restore may still be running, or the cluster is down. Check with VALIDATE;"
        echo "        Reset Stack stops a running restore. Workload not started."
        exit 1
    fi

    RENDERED_MANIFEST="$(
        mktemp "${TMPDIR:-/tmp}/mysql-sysbench-workload.XXXXXXXXXX"
    )"

    render_workload_manifest \
        "${workload_manifest}" \
        "${RENDERED_MANIFEST}" \
        "${workload_image}"
    if kubectl_scoped get pod "${pod_name}" \
        -n "${namespace}" >/dev/null 2>&1
    then
        local phase
        local deletion_timestamp
        phase="$(
            kubectl_scoped get pod "${pod_name}" \
                -n "${namespace}" \
                -o jsonpath='{.status.phase}' \
                2>/dev/null || echo "Unknown"
        )"
        deletion_timestamp="$(
            kubectl_scoped get pod "${pod_name}" \
                -n "${namespace}" \
                -o jsonpath='{.metadata.deletionTimestamp}' \
                2>/dev/null || true
        )"
        if [[ -z "${deletion_timestamp}" && "${phase}" == "Running" ]]; then
            local _live_state
            _live_state="$(mysql_workload_liveness "${namespace}" "${pod_name}" | sed -n 1p)"
            case "${_live_state}" in
                live|starting|degraded)   # dbplat-workload-degraded: degraded = the database struggles; replacing the pod would not help
                    echo "[INFO] Recent workload log (already running):"
                    kubectl_scoped logs "${pod_name}" \
                        -n "${namespace}" \
                        --tail=5 2>/dev/null || true
                    case "${_live_state}" in
                        live)     echo "STATUS: RUNNING" ;;
                        starting) echo "STATUS: STARTING" ;;
                        *)        echo "STATUS: DEGRADED"
                                  echo "[WARN] The workload runs but barely works or mostly fails -- usually the database is struggling (PLATFORM STATUS, pods)." ;;
                    esac
                    return 0
                    ;;
                *)
                    echo "[INFO] Workload pod is up but did no transactions in the last 60 s -- replacing it"
                    ;;
            esac
        fi
        echo "[INFO] Removing stale/non-running workload Pod..."
        kubectl_scoped delete pod "${pod_name}" \
            -n "${namespace}" \
            --wait=true \
            --timeout=60s \
            >/dev/null 2>&1 || true
    fi
    ensure_assessment_database
    echo "[INFO] Applying MySQL workload Pod..."
    kubectl_scoped apply \
        -f "${RENDERED_MANIFEST}" \
        -n "${namespace}"
    echo "[INFO] Waiting for workload pod to reach Running..."
    if ! kubectl_scoped wait \
        --for=condition=Ready \
        "pod/${pod_name}" \
        -n "${namespace}" \
        --timeout=180s
    then
        echo "STATUS: ERROR"
        echo "[ERROR] Workload pod failed to become Ready." >&2
        kubectl_scoped get pod "${pod_name}" \
            -n "${namespace}" \
            -o wide >&2 || true
        echo
        echo "[ERROR] Kubernetes workload events:" >&2
        kubectl_scoped describe pod "${pod_name}" \
            -n "${namespace}" |
            sed -n '/Events:/,$p' >&2 || true
        exit 1
    fi
    echo "[INFO] Waiting for sysbench to report its first transactions (up to 3 min)..."
    local _i _state=starting
    for _i in $(seq 1 36); do
        sleep 5
        _state="$(mysql_workload_liveness "${namespace}" "${pod_name}" | sed -n 1p)"
        [[ "${_state}" == "live" || "${_state}" == "degraded" ]] && break
    done
    echo "[INFO] Recent workload log:"
    kubectl_scoped logs "${pod_name}" \
        -n "${namespace}" \
        --tail=6 2>/dev/null || true
    if [[ "${_state}" == "live" ]]; then
        echo "STATUS: RUNNING"
    elif [[ "${_state}" == "degraded" ]]; then
        echo "STATUS: DEGRADED"
        echo "[WARN] sysbench started but barely works or mostly fails -- usually the database is struggling (PLATFORM STATUS, pods)."
    else
        echo "STATUS: ERROR"
        echo "[ERROR] sysbench did not report any transactions within 3 minutes (see log above)." >&2
        exit 1
    fi
}
###############################################################################
# UNSUPPORTED SCOPE (runshore-containerd-no-docker: fail closed)
###############################################################################
reject_unsupported_scope() {
    echo "STATUS: ERROR"
    echo "[ERROR] Scope '${1}' is not supported in the RunShore containerd edition (supported: kubernetes, aws, azure, gcp; Docker lives in runshore-v2)." >&2
    exit 1
}
###############################################################################
# MAIN DISPATCH
###############################################################################
CURRENT_SCOPE="$(detect_scope)"
echo "[INFO] Selected workload scope: ${CURRENT_SCOPE}" >&2
if is_kubernetes_family_scope "${CURRENT_SCOPE}"; then
    start_kubernetes_workload
else
    reject_unsupported_scope "${CURRENT_SCOPE}"
fi
