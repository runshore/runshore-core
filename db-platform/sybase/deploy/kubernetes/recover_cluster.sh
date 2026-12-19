#!/usr/bin/env bash
###############################################################################
# db-platform/sybase/deploy/kubernetes/recover_cluster.sh
#
# RECOVER for Sybase ASE on Kubernetes (a single database server pod):
#   - does nothing if the Sybase pod(s) are ready
#   - restarts a Sybase pod that stays NOT ready; ASE replays its log on
#     start-up and the data volume is kept
#   - never deletes data, never scales a stopped Sybase back up
# Device-level repair stays a separate, deliberate step
# (recover_sybase_devices_kubernetes.sh) -- RECOVER does not run it.
# Shared safety rules: platform/lib/k8s_recover_lib.sh
#
# Output contract: final line "STATUS: RECOVERED" | "STATUS: OK" | "STATUS: ERROR"
###############################################################################
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
source "${ROOT_DIR}/platform/lib/k8s_recover_lib.sh"

recover_init "SYBASE ASE RECOVERY"

# ns/pod for every Sybase pod (SYBASE_NAMESPACE narrows the search).
find_pods() {
    if [[ -n "${SYBASE_NAMESPACE:-}" ]]; then
        k get pods -n "${SYBASE_NAMESPACE}" -o jsonpath='{range .items[*]}{.metadata.namespace}{"/"}{.metadata.name}{"\n"}{end}' 2>/dev/null
    else
        k get pods -A -o jsonpath='{range .items[*]}{.metadata.namespace}{"/"}{.metadata.name}{"\n"}{end}' 2>/dev/null
    fi | grep -i 'sybase' | grep -viE 'assessment|workload|job|backup' || true
}

all_healthy() {    # [quiet]
    local p ok=0 n=0
    for p in $(find_pods); do
        n=$((n + 1))
        if pod_ready "${p%%/*}" "${p##*/}"; then
            [[ "${1:-}" == quiet ]] || echo "       ${p}: ready"
        else
            [[ "${1:-}" == quiet ]] || echo "       ${p}: NOT ready"
            ok=1
        fi
    done
    [[ "${n}" -gt 0 ]] || return 1
    return "${ok}"
}

PODS="$(find_pods)"
if [[ -z "${PODS}" ]]; then
    stopped="$(k get statefulsets,deployments -A 2>/dev/null | grep -i sybase || true)"
    [[ -n "${stopped}" ]] && recover_skip "Sybase is stopped (no running pod) -- RECOVER does not start a stopped database; use DEPLOY."
    recover_skip "Sybase is not deployed in this scope -- nothing to recover."
fi

echo "[INFO] Sybase pods:"
if all_healthy; then
    echo "[OK] Sybase ready -- nothing to recover"
    echo "STATUS: OK"
    exit 0
fi

echo
echo "[INFO] Restarting pods that stay not ready:"
for p in ${PODS}; do
    restart_unready_pods "${p%%/*}" "${p##*/}"
done

if wait_healthy all_healthy; then
    echo "[OK] Sybase recovered"
    all_healthy || true
    echo "STATUS: RECOVERED"
    exit 0
fi
all_healthy || true
recover_fail "Sybase is still not ready. Pods restarted: ${RESTARTED}. Check its log: kubectl --context ${KUBE_CONTEXT} logs -n <namespace> <sybase-pod> --tail=80. If ASE reports damaged devices, the separate device repair is db-platform/sybase/deploy/kubernetes/recover_sybase_devices_kubernetes.sh"
