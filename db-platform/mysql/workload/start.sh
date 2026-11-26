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
#   Docker
#     -> db-platform/mysql/workload/docker/start.sh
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
        print(json.load(handle).get("provider", "docker"))
except Exception:
    print("docker")
PY
    else
        echo "docker"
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

ensure_local_image_on_workers() {
    local image="$1"
    local workers
    local worker
    local lima_instance
    local minikube_profile
    local image_name
    local image_tag
    command -v docker >/dev/null 2>&1 || {
        echo "STATUS: ERROR"
        echo "[ERROR] docker is required for local Kubernetes image distribution." >&2
        exit 1
    }
    docker image inspect "${image}" >/dev/null 2>&1 || {
        echo "[INFO] Local workload image not found, building it now:"
        echo "       ${image}"

        SCOPE="${CURRENT_SCOPE}" "${SCRIPT_DIR}/kubernetes/build.sh" || {
            echo "STATUS: ERROR"
            echo "[ERROR] Workload image build failed:" >&2
            echo "        ${image}" >&2
            exit 1
        }

        docker image inspect "${image}" >/dev/null 2>&1 || {
            echo "STATUS: ERROR"
            echo "[ERROR] Workload image still missing after build:" >&2
            echo "        ${image}" >&2
            exit 1
        }
    }
    image_name="${image%%:*}"
    image_tag="${image##*:}"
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
    echo "[INFO] Ensuring local workload image on all Kubernetes workers..."
    echo "[INFO] Image: ${image}"
    while IFS= read -r worker; do
        [[ -n "${worker}" ]] || continue

        lima_instance=""
        minikube_profile=""

        # FIX: previously this case statement only recognized `lima-*`
        # worker names -- anything else (including "minikube", the exact
        # node name confirmed live via `kubectl get nodes` for this
        # scope) fell through to the `*)` branch and errored with
        # "Unable to map Kubernetes worker to Lima instance". This
        # function assumed every local Kubernetes worker was a Lima
        # instance, with no branch for Minikube at all. Minikube ships
        # its own built-in image loader (`minikube image load`) --
        # simpler than replicating Lima's manual docker-save-pipe-to-
        # nerdctl approach, and the intended mechanism for exactly this.
        #
        # The `limactl` prerequisite check (previously unconditional at
        # the top of this function) is now scoped to only the Lima
        # branch, since requiring it for every invocation would
        # incorrectly block Minikube deployments that don't have
        # limactl installed at all.
        case "${worker}" in
            lima-*)
                lima_instance="${worker#lima-}"
                command -v limactl >/dev/null 2>&1 || {
                    echo "STATUS: ERROR"
                    echo "[ERROR] limactl is required for local Kubernetes image distribution on Lima." >&2
                    exit 1
                }
                ;;
            minikube)
                minikube_profile="${worker}"
                command -v minikube >/dev/null 2>&1 || {
                    echo "STATUS: ERROR"
                    echo "[ERROR] minikube is required for local Kubernetes image distribution on Minikube." >&2
                    exit 1
                }
                ;;
            *)
                echo "STATUS: ERROR"
                echo "[ERROR] Unable to map Kubernetes worker to a known local runtime (Lima or Minikube):"
                echo "        ${worker}" >&2
                exit 1
                ;;
        esac

        if [[ -n "${minikube_profile}" ]]; then
            if minikube ssh -p "${minikube_profile}" -- \
                bash -lc "
                    sudo crictl images 2>/dev/null |
                    awk -v image='${image_name}' -v tag='${image_tag}' -v slash='/' '
                        { n = split(\$1, p, slash); base = p[n] }
                        base == image && \$2 == tag { found=1 }
                        END { exit(found ? 0 : 1) }
                    '
                " >/dev/null 2>&1
            then
                echo "[OK] ${worker}: ${image} already present"
                continue
            fi
            echo "[INFO] ${worker}: ${image} missing; importing via 'minikube image load'..."
            local import_attempt
            local import_verified="false"
            for import_attempt in 1 2 3; do
                minikube image load "${image}" -p "${minikube_profile}" || true
                if minikube ssh -p "${minikube_profile}" -- \
                    bash -lc "
                        sudo crictl images 2>/dev/null |
                        awk -v image='${image_name}' -v tag='${image_tag}' -v slash='/' '
                            { n = split(\$1, p, slash); base = p[n] }
                            base == image && \$2 == tag { found=1 }
                            END { exit(found ? 0 : 1) }
                        '
                    " >/dev/null 2>&1
                then
                    import_verified="true"
                    break
                fi
                echo "[WARN] ${worker}: import attempt ${import_attempt}/3 failed verification -- retrying..."
                sleep 3
            done
            if [[ "${import_verified}" != "true" ]]; then
                echo "STATUS: ERROR"
                echo "[ERROR] Image import verification failed after 3 attempts:"
                echo "        worker=${worker}"
                echo "        image=${image}" >&2
                exit 1
            fi
            echo "[OK] ${worker}: image imported and verified"
        fi
    done <<< "${workers}"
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
# DOCKER WORKLOAD
#
# Docker has its own complete lifecycle implementation.
#
# IMPORTANT:
#   Do NOT install Sysbench into mysql-assessment here.
#
# The Docker implementation uses:
#
#   db-platform/mysql/workload/docker/start.sh
#
# which runs Sysbench from the dedicated mysql-sysbench-workload sidecar.
###############################################################################
start_docker_workload() {
    local docker_start="${SCRIPT_DIR}/docker/start.sh"
    [[ -x "${docker_start}" ]] || {
        echo "STATUS: ERROR"
        echo "[ERROR] Docker workload implementation is missing or not executable:"
        echo "        ${docker_start}" >&2
        exit 1
    }
    exec bash "${docker_start}"
}
###############################################################################
# MAIN DISPATCH
###############################################################################
CURRENT_SCOPE="$(detect_scope)"
echo "[INFO] Selected workload scope: ${CURRENT_SCOPE}" >&2
if is_kubernetes_family_scope "${CURRENT_SCOPE}"; then
    start_kubernetes_workload
else
    start_docker_workload
fi
