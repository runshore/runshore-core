#!/usr/bin/env bash
###############################################################################
# db-platform/mysql/deploy/kubernetes/recover_cluster.sh
#
# Recover a Percona XtraDB Cluster (PXC) after a FULL cluster crash -- e.g.
# all nodes stopped at once when minikube/Docker Desktop was shut down.
#
# In that state no node knows it holds the latest data, so none bootstraps.
# The operator's autoRecovery normally handles it; when it cannot (seen live:
# "invalid log format" parsing LAST_LINE), the documented manual step is to
# signal the node with the HIGHEST seqno to bootstrap (kill -s USR1 1).
#
# Safety:
#   - Does nothing if the cluster is already ready (only heals PITR).
#   - Refuses unless EVERY PXC pod reports the full-crash state with the SAME
#     cluster UUID (a partially running cluster must never be re-bootstrapped).
#   - Chooses the node strictly by highest seqno; logs the decision.
#
# Output contract: final line "STATUS: RECOVERED" | "STATUS: OK" | "STATUS: ERROR"
###############################################################################

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
CLUSTER="${PXC_CLUSTER_NAME:-pxc-db}"
POD_PREFIX="${CLUSTER}-pxc-"
PITR_DEPLOYMENT="${CLUSTER}-pitr"
READY_TIMEOUT_SECONDS="${RECOVER_READY_TIMEOUT:-600}"

fail() {
    echo "[ERROR] $*" >&2
    echo "STATUS: ERROR"
    exit 1
}

###############################################################################
# Scope / context (explicit SCOPE first, persisted scope as fallback)
###############################################################################
detect_scope() {
    if [[ -n "${SCOPE:-}" ]]; then
        echo "${SCOPE}"
        return
    fi
    local scope_file="${ROOT_DIR}/runtime/state/scope.json"
    if [[ -f "${scope_file}" ]]; then
        python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("provider","docker"))' \
            "${scope_file}" 2>/dev/null || echo "docker"
    else
        echo "docker"
    fi
}

CURRENT_SCOPE="$(detect_scope)"
case "${CURRENT_SCOPE}" in
    kubernetes|aws|azure|gcp) ;;
    *) fail "RECOVER is only available for Kubernetes-family scopes (current: ${CURRENT_SCOPE})" ;;
esac

SCOPE="${CURRENT_SCOPE}" source "${ROOT_DIR}/shared/env/resolve_scope.sh"
[[ -n "${KUBE_CONTEXT:-}" ]] || fail "No Kubernetes context resolved for SCOPE=${CURRENT_SCOPE}"

k() { kubectl --context "${KUBE_CONTEXT}" --request-timeout=20s "$@"; }

echo "=================================================="
echo " MYSQL (PXC) CLUSTER RECOVERY"
echo "=================================================="
echo "[INFO] Scope     : ${CURRENT_SCOPE}"
echo "[INFO] Context   : ${KUBE_CONTEXT}"
echo "[INFO] Namespace : ${NAMESPACE}"
echo "[INFO] Cluster   : ${CLUSTER}"

# Same rule as the other databases (platform/lib/k8s_recover_lib.sh): nothing
# running or nothing deployed is reported as [SKIP], like VALIDATE.
if ! k get --raw=/readyz >/dev/null 2>&1; then
    echo "[SKIP] Kubernetes (${KUBE_CONTEXT}) is not running -- nothing to recover. Start it with DEPLOY; use RECOVER if MySQL is still unhealthy after that."
    echo "STATUS: SKIPPED"
    exit 0
fi
if ! k get pxc "${CLUSTER}" -n "${NAMESPACE}" >/dev/null 2>&1; then
    echo "[SKIP] MySQL (PXC cluster ${CLUSTER}) is not deployed in this scope -- nothing to recover."
    echo "STATUS: SKIPPED"
    exit 0
fi

cluster_state() {
    k get pxc "${CLUSTER}" -n "${NAMESPACE}" -o jsonpath='{.status.state}' 2>/dev/null || true
}

heal_pitr() {
    if ! k get deploy "${PITR_DEPLOYMENT}" -n "${NAMESPACE}" >/dev/null 2>&1; then
        return 0
    fi
    local available
    available="$(k get deploy "${PITR_DEPLOYMENT}" -n "${NAMESPACE}" \
        -o jsonpath='{.status.availableReplicas}' 2>/dev/null || true)"
    if [[ "${available:-0}" -ge 1 ]]; then
        echo "[OK] PITR collector available"
        return 0
    fi
    echo "[INFO] PITR collector not available -- restarting it"
    k rollout restart "deploy/${PITR_DEPLOYMENT}" -n "${NAMESPACE}" >/dev/null
    if k rollout status "deploy/${PITR_DEPLOYMENT}" -n "${NAMESPACE}" --timeout=180s; then
        echo "[OK] PITR collector restarted"
    else
        echo "[WARN] PITR collector did not become available within 180s"
    fi
}

###############################################################################
# Preflight: every Kubernetes node must be Ready (otherwise logs/exec hang
# and pod statuses are stale -- seen live during recovery).
###############################################################################
NOT_READY="$(k get nodes -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' 2>/dev/null |
    awk '$2 != "True" {print $1}')"
if [[ -n "${NOT_READY}" ]]; then
    fail "Kubernetes node(s) not Ready: ${NOT_READY}. Recover the node first (e.g. 'minikube start'), then retry RECOVER."
fi
echo "[OK] Kubernetes nodes Ready"
# dbplat-disk-check: never restart PXC onto a full disk (it froze, then crashed)
source "${ROOT_DIR}/platform/lib/k8s_disk_check.sh"
dbplat_check_node_disk || fail "Kubernetes node disk is almost full -- free space first (see above), then retry RECOVER."

ROOT_PW="$(k get secret "${CLUSTER}-secrets" -n "${NAMESPACE}" -o jsonpath='{.data.root}' 2>/dev/null | base64 -d 2>/dev/null || true)"
[[ -n "${ROOT_PW}" ]] || fail "Could not read MySQL root password from secret ${CLUSTER}-secrets"

list_pxc_pods() {
    k get pods -n "${NAMESPACE}" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' |
        grep "^${POD_PREFIX}[0-9][0-9]*$" || true
}

# Prints "<size> <state> <status>" for a pod, empty if mysqld does not answer.
galera_state() {
    k exec -n "${NAMESPACE}" "$1" -c pxc -- env MYSQL_PWD="${ROOT_PW}" \
        mysql -uroot -N -B -e "SHOW STATUS WHERE Variable_name IN ('wsrep_cluster_size','wsrep_local_state_comment','wsrep_cluster_status');" 2>/dev/null |
        awk '{v[$1]=$2} END { if (v["wsrep_cluster_size"] != "") print v["wsrep_cluster_size"], v["wsrep_local_state_comment"], v["wsrep_cluster_status"] }'
}

# True when every PXC pod is Synced in a Primary cluster of full size.
galera_healthy() {
    local pods count pod st
    pods="$(list_pxc_pods)"
    count="$(printf '%s\n' "${pods}" | grep -c . || true)"
    [[ "${count}" -gt 0 ]] || return 1
    while IFS= read -r pod; do
        [[ -n "${pod}" ]] || continue
        st="$(galera_state "${pod}")"
        echo "       ${pod}: ${st:-mysqld not answering}"
        set -- ${st}
        [[ "${1:-}" == "${count}" && "${2:-}" == "Synced" && "${3:-}" == "Primary" ]] || return 1
    done <<< "${pods}"
    return 0
}

# True when mysqld on the pod answers at all (any state).
mysqld_answers() {
    k exec -n "${NAMESPACE}" "$1" -c pxc -- env MYSQL_PWD="${ROOT_PW}" \
        mysqladmin -uroot ping 2>/dev/null | grep -q 'alive'
}

###############################################################################
# 1. Already healthy?
###############################################################################
STATE="$(cluster_state)"
echo "[INFO] Operator-reported state: ${STATE:-unknown} (informational; Galera state is authoritative)"

echo "[INFO] Galera state per node:"
if galera_healthy; then
    echo "[OK] Galera cluster healthy (all nodes Synced, Primary) -- nothing to recover"
    heal_pitr
    echo "STATUS: OK"
    exit 0
fi

###############################################################################
# 2. Collect each node's full-crash report (LAST_LINE:<host>:<uuid>:<seqno>:)
###############################################################################
PODS="$(list_pxc_pods)"
[[ -n "${PODS}" ]] || fail "No PXC pods (${POD_PREFIX}N) found"

BEST_POD=""
BEST_SEQNO=-1
CLUSTER_UUID=""
NODE_COUNT=0

echo
echo "[INFO] Reading full-crash reports from each node:"
while IFS= read -r pod; do
    [[ -n "${pod}" ]] || continue
    NODE_COUNT=$((NODE_COUNT + 1))

    line="$(k logs -n "${NAMESPACE}" "${pod}" -c pxc --tail=1000 2>/dev/null |
        grep -o 'LAST_LINE:[^#]*' | tail -1 || true)"

    if mysqld_answers "${pod}"; then
        fail "${pod}: MySQL is running. This is not a full cluster crash -- refusing to bootstrap (would risk splitting the cluster)."
    fi

    if [[ -z "${line}" ]]; then
        fail "${pod} is NOT reporting a full cluster crash. Refusing to bootstrap: part of the cluster may still be running. Check: kubectl logs -n ${NAMESPACE} ${pod} -c pxc --tail=50"
    fi

    # dbplat-lastline-formats: operator 1.19.x writes LAST_LINE:<host>:<seqno>:
    # and 1.20+ writes LAST_LINE:<host>:<uuid>:<seqno>: -- read both. The cluster
    # UUID is taken from the node's own grastate.dat (present in both versions).
    IFS=: read -r _ _ll1 _ll2 _ll3 _ <<< "${line}"
    if [[ -n "${_ll3}" ]]; then seqno="${_ll3}"; else seqno="${_ll2}"; fi
    uuid="$(k exec -n "${NAMESPACE}" "${pod}" -c pxc -- sed -n 's/^uuid:[[:space:]]*//p' /var/lib/mysql/grastate.dat 2>/dev/null | tr -d '\r' || true)"
    if [[ -z "${uuid}" && -n "${_ll3}" ]]; then uuid="${_ll2}"; fi
    [[ -n "${uuid}" ]] || fail "${pod}: could not read the cluster UUID (grastate.dat). Refusing to bootstrap."

    [[ "${seqno}" =~ ^-?[0-9]+$ ]] || fail "${pod}: could not parse seqno from: ${line}"

    echo "       ${pod}  uuid=${uuid}  seqno=${seqno}"

    if [[ -z "${CLUSTER_UUID}" ]]; then
        CLUSTER_UUID="${uuid}"
    elif [[ "${uuid}" != "${CLUSTER_UUID}" ]]; then
        fail "Nodes report different cluster UUIDs (${CLUSTER_UUID} vs ${uuid}). Refusing to bootstrap -- manual investigation required."
    fi

    if [[ "${seqno}" -gt "${BEST_SEQNO}" ]]; then
        BEST_SEQNO="${seqno}"
        BEST_POD="${pod}"
    fi
done <<< "${PODS}"

[[ -n "${BEST_POD}" ]] || fail "Could not determine the most advanced node"

echo
echo "[DECISION] Bootstrap from ${BEST_POD} (highest seqno ${BEST_SEQNO} of ${NODE_COUNT} nodes)."
echo "           Other nodes rejoin and receive any newer data from it -- no committed data is lost."

###############################################################################
# 3. Signal the most advanced node to bootstrap (operator-documented step)
###############################################################################
k exec -n "${NAMESPACE}" "${BEST_POD}" -c pxc -- sh -c 'kill -s USR1 1' ||
    fail "Failed to signal ${BEST_POD} to bootstrap"
echo "[OK] Bootstrap signal sent to ${BEST_POD}"

###############################################################################
# 4. Wait for the cluster to become ready
###############################################################################
echo "[INFO] Waiting up to ${READY_TIMEOUT_SECONDS}s for all nodes to be Synced in a Primary cluster..."
elapsed=0
recovered="false"
while [[ "${elapsed}" -lt "${READY_TIMEOUT_SECONDS}" ]]; do
    sleep 15
    elapsed=$((elapsed + 15))
    echo "  [${elapsed}s]"
    if galera_healthy; then
        recovered="true"
        break
    fi
done

if [[ "${recovered}" != "true" ]]; then
    fail "Cluster did not become fully Synced within ${READY_TIMEOUT_SECONDS}s. Nodes may still be transferring data -- check again shortly, or inspect: kubectl logs -n ${NAMESPACE} ${BEST_POD} -c pxc --tail=50"
fi

echo "[OK] Galera cluster recovered: all nodes Synced, Primary"

###############################################################################
# 5. Heal dependants
###############################################################################
heal_pitr

echo
k get pxc "${CLUSTER}" -n "${NAMESPACE}" || true
echo "STATUS: RECOVERED"
