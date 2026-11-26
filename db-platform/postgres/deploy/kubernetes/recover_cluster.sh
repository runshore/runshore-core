#!/usr/bin/env bash
###############################################################################
# db-platform/postgres/deploy/kubernetes/recover_cluster.sh
#
# RECOVER for PostgreSQL (CloudNativePG). CloudNativePG already fails over
# and replaces instances on its own; this handles what it leaves stuck,
# e.g. after minikube or Docker Desktop was shut down:
#   - does nothing if every cluster is healthy
#   - restarts instance pods that stay NOT ready (data volumes are kept)
#   - never deletes data, never forces a promotion, never resumes a cluster
#     that was deliberately paused (hibernated)
# Shared safety rules: platform/lib/k8s_recover_lib.sh
#
# Output contract: final line "STATUS: RECOVERED" | "STATUS: OK" | "STATUS: ERROR"
###############################################################################
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
source "${ROOT_DIR}/platform/lib/k8s_recover_lib.sh"

recover_init "POSTGRESQL (CloudNativePG) CLUSTER RECOVERY"

CRD="clusters.postgresql.cnpg.io"
if [[ -n "${PG_NAMESPACE:-}" && -n "${CNPG_CLUSTER:-}" ]]; then
    CLUSTERS="${PG_NAMESPACE}/${CNPG_CLUSTER}"
else
    CLUSTERS="$(k get "${CRD}" -A -o jsonpath='{range .items[*]}{.metadata.namespace}{"/"}{.metadata.name}{"\n"}{end}' 2>/dev/null || true)"
fi
[[ -n "${CLUSTERS}" ]] || recover_skip "PostgreSQL is not deployed in this scope -- nothing to recover."

cluster_line() {   # ns name -> "phase|ready|instances|hibernation"
    k get "${CRD}" "$2" -n "$1" -o jsonpath='{.status.phase}{"|"}{.status.readyInstances}{"|"}{.spec.instances}{"|"}{.metadata.annotations.cnpg\.io/hibernation}' 2>/dev/null || true
}

all_healthy() {    # [quiet]
    local c ns name line phase ready inst ok=0
    for c in ${CLUSTERS}; do
        ns="${c%%/*}"; name="${c##*/}"
        line="$(cluster_line "${ns}" "${name}")"
        IFS='|' read -r phase ready inst _ <<< "${line}"
        [[ "${1:-}" == quiet ]] || echo "       ${ns}/${name}: ${phase:-unknown} (${ready:-0}/${inst:-?} instances ready)"
        [[ "${phase}" == "Cluster in healthy state" && -n "${inst}" && "${ready:-0}" == "${inst}" ]] || ok=1
    done
    return "${ok}"
}

echo "[INFO] Cluster state:"
if all_healthy; then
    echo "[OK] PostgreSQL healthy -- nothing to recover"
    echo "STATUS: OK"
    exit 0
fi

echo
echo "[INFO] Checking instance pods:"
for c in ${CLUSTERS}; do
    ns="${c%%/*}"; name="${c##*/}"
    IFS='|' read -r _ _ _ hib <<< "$(cluster_line "${ns}" "${name}")"
    if [[ "${hib}" == "on" ]]; then
        echo "       ${ns}/${name}: paused (hibernated) on purpose -- RECOVER does not resume a paused database"
        continue
    fi
    pods="$(k get pods -n "${ns}" -l "cnpg.io/cluster=${name}" -o jsonpath='{range .items[*]}{.metadata.name}{" "}{end}' 2>/dev/null || true)"
    [[ -n "${pods}" ]] || { echo "       ${ns}/${name}: no instance pods yet -- the operator is creating them"; continue; }
    restart_unready_pods "${ns}" "${pods}"
done

if wait_healthy all_healthy; then
    echo "[OK] PostgreSQL recovered"
    all_healthy || true
    echo "STATUS: RECOVERED"
    exit 0
fi
all_healthy || true
recover_fail "PostgreSQL is still not healthy. Pods restarted: ${RESTARTED}. Check what the operator reports: kubectl --context ${KUBE_CONTEXT} get ${CRD} -A ; kubectl --context ${KUBE_CONTEXT} describe ${CRD} -n <namespace> <cluster>"
