#!/usr/bin/env bash

set -euo pipefail

NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
PXC_CLUSTER_NAME="${PXC_CLUSTER_NAME:-pxc-db}"
PXC_PODS=("${PXC_CLUSTER_NAME}-pxc-0" "${PXC_CLUSTER_NAME}-pxc-1" "${PXC_CLUSTER_NAME}-pxc-2")

###############################################################################
# Checks real WSREP status directly on each PXC node (not the PXC CR's
# aggregate .status.state field, which is confirmed this session to lag or
# go stale independently of actual node health -- e.g. showing
# "initializing" for 47+ minutes while nodes were genuinely healthy, and
# separately being unable to update AT ALL while the operator can't parse
# a crash-recovery marker). This is the same query used manually,
# repeatedly, throughout today's diagnosis -- scripted so it doesn't need
# retyping per node each time.
#
# A node is considered genuinely synced only if ALL FOUR match:
#   wsrep_local_state_comment = Synced
#   wsrep_cluster_status      = Primary
#   wsrep_ready               = ON
#   wsrep_cluster_size        = the expected node count (all nodes must
#                                agree on this, not just report >0)
###############################################################################

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

EXPECTED_SIZE="${#PXC_PODS[@]}"

PXC_ROOT_PASSWORD="$(
    kubectl get secret "${PXC_CLUSTER_NAME}-secrets" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.root}' 2>/dev/null | base64 -d
)"

if [[ -z "${PXC_ROOT_PASSWORD}" ]]; then
    log "ERROR: could not read PXC root password from secret '${PXC_CLUSTER_NAME}-secrets' -- is the cluster deployed?"
    exit 1
fi

log "Checking WSREP status on ${#PXC_PODS[@]} PXC nodes (expecting cluster_size=${EXPECTED_SIZE})..."
log ""

ALL_SYNCED=true

for pod in "${PXC_PODS[@]}"; do
    status_output="$(
        kubectl -n "${NAMESPACE}" exec "${pod}" -c pxc -- \
            env MYSQL_PWD="${PXC_ROOT_PASSWORD}" \
            mysql -uroot -e "SHOW STATUS LIKE 'wsrep_%';" 2>&1 || true
    )"

    state="$(printf '%s\n' "${status_output}" | awk -F'\t' '/wsrep_local_state_comment/ {print $2}')"
    cluster_status="$(printf '%s\n' "${status_output}" | awk -F'\t' '/wsrep_cluster_status/ {print $2}')"
    ready="$(printf '%s\n' "${status_output}" | awk -F'\t' '/wsrep_ready/ {print $2}')"
    size="$(printf '%s\n' "${status_output}" | awk -F'\t' '/wsrep_cluster_size/ {print $2}')"

    if [[ -z "${state}" && -z "${cluster_status}" && -z "${ready}" && -z "${size}" ]]; then
        log "  ${pod}: [FAIL] mysqld not responding (connection refused or crashed)"
        ALL_SYNCED=false
        continue
    fi

    if [[ "${state}" == "Synced" && "${cluster_status}" == "Primary" && "${ready}" == "ON" && "${size}" == "${EXPECTED_SIZE}" ]]; then
        log "  ${pod}: [OK] Synced / Primary / wsrep_ready=ON / cluster_size=${size}"
    else
        log "  ${pod}: [FAIL] state=${state:-<empty>} cluster_status=${cluster_status:-<empty>} ready=${ready:-<empty>} cluster_size=${size:-<empty>} (expected cluster_size=${EXPECTED_SIZE})"
        ALL_SYNCED=false
    fi
done

log ""

if [[ "${ALL_SYNCED}" == "true" ]]; then
    log "All ${#PXC_PODS[@]} nodes are Synced/Primary/Ready with matching cluster_size=${EXPECTED_SIZE}."
    log "PXC cluster is genuinely healthy."
    exit 0
else
    log "One or more nodes are NOT in sync. PXC is not genuinely healthy right now,"
    log "regardless of what 'kubectl get pxc' or pod READY columns report."
    log "If nodes show 'mysqld not responding', check for a crash marker with:"
    log "  bash tools/check_mysql_crash.sh"
    exit 1
fi
