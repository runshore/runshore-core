#!/usr/bin/env bash
###############################################################################
# db-platform/mongodb/deploy/kubernetes/recover_cluster.sh
#
# RECOVER for MongoDB (Percona Operator for MongoDB, "psmdb"). The replica
# set elects a new primary on its own while a majority of members is up;
# this handles what is left stuck, e.g. after minikube or Docker Desktop was
# shut down:
#   - does nothing if every cluster is ready
#   - restarts member pods that stay NOT ready (data volumes are kept)
#   - never forces a replica-set reconfiguration: if a majority of members is
#     gone, forcing a new primary can lose data, so it stops and explains
#   - never resumes a cluster that was deliberately paused
# Shared safety rules: platform/lib/k8s_recover_lib.sh
#
# Output contract: final line "STATUS: RECOVERED" | "STATUS: OK" | "STATUS: ERROR"
###############################################################################
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
source "${ROOT_DIR}/platform/lib/k8s_recover_lib.sh"

recover_init "MONGODB (Percona Server for MongoDB) CLUSTER RECOVERY"

CRD="perconaservermongodbs.psmdb.percona.com"
if [[ -n "${MONGODB_NAMESPACE:-}" && -n "${PSMDB_CLUSTER_NAME:-}" ]]; then
    CLUSTERS="${MONGODB_NAMESPACE}/${PSMDB_CLUSTER_NAME}"
else
    CLUSTERS="$(k get "${CRD}" -A -o jsonpath='{range .items[*]}{.metadata.namespace}{"/"}{.metadata.name}{"\n"}{end}' 2>/dev/null || true)"
fi
[[ -n "${CLUSTERS}" ]] || recover_skip "MongoDB is not deployed in this scope -- nothing to recover."

cluster_line() {   # ns name -> "state|pause"
    k get "${CRD}" "$2" -n "$1" -o jsonpath='{.status.state}{"|"}{.spec.pause}' 2>/dev/null || true
}

all_healthy() {    # [quiet]
    local c ns name state ok=0
    for c in ${CLUSTERS}; do
        ns="${c%%/*}"; name="${c##*/}"
        IFS='|' read -r state _ <<< "$(cluster_line "${ns}" "${name}")"
        [[ "${1:-}" == quiet ]] || echo "       ${ns}/${name}: ${state:-unknown}"
        [[ "${state}" == "ready" ]] || ok=1
    done
    return "${ok}"
}

echo "[INFO] Cluster state:"
if all_healthy; then
    echo "[OK] MongoDB ready -- nothing to recover"
    echo "STATUS: OK"
    exit 0
fi

echo
echo "[INFO] Checking member pods:"
for c in ${CLUSTERS}; do
    ns="${c%%/*}"; name="${c##*/}"
    IFS='|' read -r _ pause <<< "$(cluster_line "${ns}" "${name}")"
    if [[ "${pause}" == "true" ]]; then
        echo "       ${ns}/${name}: paused on purpose -- RECOVER does not resume a paused database"
        continue
    fi
    pods="$(k get pods -n "${ns}" -l "app.kubernetes.io/instance=${name}" -o jsonpath='{range .items[*]}{.metadata.name}{" "}{end}' 2>/dev/null || true)"
    [[ -n "${pods}" ]] || { echo "       ${ns}/${name}: no member pods yet -- the operator is creating them"; continue; }
    restart_unready_pods "${ns}" "${pods}"
done

if wait_healthy all_healthy; then
    echo "[OK] MongoDB recovered"
    all_healthy || true
    echo "STATUS: RECOVERED"
    exit 0
fi
all_healthy || true
recover_fail "MongoDB is still not ready. Pods restarted: ${RESTARTED}. If most replica-set members are gone, a new primary cannot be elected safely -- RECOVER will not force one (that can lose data). Check: kubectl --context ${KUBE_CONTEXT} get ${CRD} -A ; kubectl --context ${KUBE_CONTEXT} get pods -A -l app.kubernetes.io/name=percona-server-mongodb"
