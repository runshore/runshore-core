#!/usr/bin/env bash
###############################################################################
# platform/lib/k8s_recover_lib.sh -- shared steps for the RECOVER action
# (PostgreSQL, MongoDB, Sybase; MySQL keeps its own Galera-specific script).
#
# The only change RECOVER ever makes here is restarting a database pod that
# is NOT ready, and only when that is known to be safe:
#   - the pod is managed by a controller that recreates it (StatefulSet,
#     ReplicaSet or the CloudNativePG Cluster), and
#   - its data lives on a PersistentVolumeClaim (kept across the restart), and
#   - it has been unready for a while (not just starting up).
# Data volumes are never deleted. Anything else is reported, not forced.
#
# Output contract (same as MySQL): last line STATUS: OK | RECOVERED | SKIPPED | ERROR
# SKIPPED (with a [SKIP] line, like VALIDATE): Kubernetes is not running, or the
# database is not deployed in this scope -- nothing to recover.
###############################################################################

RECOVER_MIN_POD_AGE="${RECOVER_MIN_POD_AGE:-120}"
RECOVER_READY_TIMEOUT="${RECOVER_READY_TIMEOUT:-600}"

recover_fail() {
    echo "[ERROR] $*" >&2
    echo "STATUS: ERROR"
    exit 1
}

recover_skip() {
    echo "[SKIP] $*"
    echo "STATUS: SKIPPED"
    exit 0
}

k() { kubectl --context "${KUBE_CONTEXT}" --request-timeout=20s "$@"; }

# recover_init "<title>"  -- scope, context and node checks (same as MySQL).
recover_init() {
    local scope_file="${ROOT_DIR}/runtime/state/scope.json"
    local current="${SCOPE:-}"
    if [[ -z "${current}" && -f "${scope_file}" ]]; then
        current="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("provider","docker"))' "${scope_file}" 2>/dev/null || echo docker)"
    fi
    current="${current:-docker}"
    case "${current}" in
        kubernetes|aws|azure|gcp) ;;
        *) recover_fail "RECOVER is only available for Kubernetes-family scopes (current: ${current})" ;;
    esac
    SCOPE="${current}" source "${ROOT_DIR}/shared/env/resolve_scope.sh"
    [[ -n "${KUBE_CONTEXT:-}" ]] || recover_fail "No Kubernetes context resolved for SCOPE=${current}"
    RECOVER_SCOPE="${current}"

    echo "=================================================="
    echo " $1"
    echo "=================================================="
    echo "[INFO] Scope     : ${RECOVER_SCOPE}"
    echo "[INFO] Context   : ${KUBE_CONTEXT}"

    if ! k get --raw=/readyz >/dev/null 2>&1; then
        recover_skip "Kubernetes (${KUBE_CONTEXT}) is not running -- nothing to recover. Start it with DEPLOY; use RECOVER if a database is still unhealthy after that."
    fi

    local not_ready
    not_ready="$(k get nodes -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' 2>/dev/null |
        awk '$2 != "True" {print $1}' || true)"
    if [[ -n "${not_ready}" ]]; then
        recover_fail "Kubernetes node(s) not Ready: ${not_ready}. Recover the node first (e.g. 'minikube start' or DEPLOY), then retry RECOVER."
    fi
    if ! k get nodes >/dev/null 2>&1; then
        recover_fail "The Kubernetes cluster (${KUBE_CONTEXT}) is not reachable. Start it with DEPLOY, then retry RECOVER."
    fi
    echo "[OK] Kubernetes nodes Ready"
    # dbplat-disk-check: never restart a database onto a full disk
    source "${ROOT_DIR}/platform/lib/k8s_disk_check.sh"
    if ! dbplat_check_node_disk; then
        recover_fail "Kubernetes node disk is almost full -- free space first (see above), then retry RECOVER."
    fi
}

pod_ready() {   # ns pod
    [[ "$(k get pod "$2" -n "$1" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)" == "True" ]]
}

pod_age() {     # ns pod -> seconds since creation (0 if unknown)
    local ts
    ts="$(k get pod "$2" -n "$1" -o jsonpath='{.metadata.creationTimestamp}' 2>/dev/null || true)"
    python3 -c 'import sys,datetime as d
try:
    t=d.datetime.strptime(sys.argv[1],"%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=d.timezone.utc)
    print(int((d.datetime.now(d.timezone.utc)-t).total_seconds()))
except Exception: print(0)' "${ts}"
}

# Prints why a pod must NOT be restarted, or nothing when it is safe.
pod_restart_blocker() {   # ns pod
    local owner phase pvcs
    phase="$(k get pod "$2" -n "$1" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
    [[ "${phase}" == "Succeeded" ]] && { echo "finished job pod"; return; }
    owner="$(k get pod "$2" -n "$1" -o jsonpath='{.metadata.ownerReferences[0].kind}' 2>/dev/null || true)"
    case "${owner}" in
        StatefulSet|ReplicaSet|Cluster) ;;
        *) echo "not recreated automatically (owner: ${owner:-none})"; return ;;
    esac
    pvcs="$(k get pod "$2" -n "$1" -o jsonpath='{.spec.volumes[*].persistentVolumeClaim.claimName}' 2>/dev/null || true)"
    [[ -n "${pvcs}" ]] || { echo "data is not on a persistent volume"; return; }
}

# restart_unready_pods ns "pod1 pod2 ..." -- prints what it did; sets RESTARTED.
RESTARTED=0
restart_unready_pods() {
    local ns="$1" pod age why
    for pod in $2; do
        if pod_ready "${ns}" "${pod}"; then
            echo "       ${pod}: ready"
            continue
        fi
        why="$(pod_restart_blocker "${ns}" "${pod}")"
        if [[ -n "${why}" ]]; then
            echo "       ${pod}: not ready -- left alone (${why})"
            continue
        fi
        age="$(pod_age "${ns}" "${pod}")"
        if [[ "${age}" -lt "${RECOVER_MIN_POD_AGE}" ]]; then
            echo "       ${pod}: not ready but only ${age}s old -- still starting, left alone"
            continue
        fi
        echo "       ${pod}: not ready for ${age}s -- restarting it (its data volume is kept)"
        k delete pod "${pod}" -n "${ns}" --wait=false >/dev/null || echo "       [WARN] could not restart ${pod}"
        RESTARTED=$((RESTARTED + 1))
    done
}

# wait_healthy <function> -- polls the function until it succeeds or times out.
wait_healthy() {
    local elapsed=0
    echo "[INFO] Waiting up to ${RECOVER_READY_TIMEOUT}s for a healthy state..."
    while [[ "${elapsed}" -lt "${RECOVER_READY_TIMEOUT}" ]]; do
        sleep 15
        elapsed=$((elapsed + 15))
        echo "  [${elapsed}s]"
        if "$1" quiet; then return 0; fi
    done
    return 1
}
