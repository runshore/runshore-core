#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"
ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../../" && pwd
)"

source "${ROOT_DIR}/shared/env/mysql.env"

NAMESPACE="${MYSQL_NAMESPACE}"
REPLICA_NAME="mysql-async-replica"
REPLICA_SERVICE="${REPLICA_NAME}"
REPLICA_SECRET="${REPLICA_NAME}-secret"
REPLICA_PVC="mysql-data-${REPLICA_NAME}-0"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

###############################################################################
# Teardown: standalone async MySQL replica ONLY.
#
# This never touches PXC (pxc-db, its pods, its secrets, or its data) --
# only the separate, disposable standalone replica created by
# run_replication.sh. Safe to run repeatedly: every step below is a no-op
# if the resource in question doesn't exist.
#
# Order matters: the StatefulSet is deleted first (--cascade=foreground
# waits for its pod to actually terminate before returning), THEN the PVC.
# Deleting the PVC while the pod still holds the volume can leave the
# volume in a Terminating/stuck state.
###############################################################################

log "Tearing down standalone MySQL async replica in namespace '${NAMESPACE}'..."

if kubectl get statefulset "${REPLICA_NAME}" -n "${NAMESPACE}" >/dev/null 2>&1; then
    log "Deleting StatefulSet '${REPLICA_NAME}' (waiting for pod termination)..."
    kubectl delete statefulset "${REPLICA_NAME}" \
        -n "${NAMESPACE}" \
        --cascade=foreground \
        --ignore-not-found
else
    log "StatefulSet '${REPLICA_NAME}' not present, skipping."
fi

if kubectl get service "${REPLICA_SERVICE}" -n "${NAMESPACE}" >/dev/null 2>&1; then
    log "Deleting Service '${REPLICA_SERVICE}'..."
    kubectl delete service "${REPLICA_SERVICE}" \
        -n "${NAMESPACE}" \
        --ignore-not-found
else
    log "Service '${REPLICA_SERVICE}' not present, skipping."
fi

if kubectl get pvc "${REPLICA_PVC}" -n "${NAMESPACE}" >/dev/null 2>&1; then
    log "Deleting PVC '${REPLICA_PVC}'..."
    kubectl delete pvc "${REPLICA_PVC}" \
        -n "${NAMESPACE}" \
        --ignore-not-found

    log "Waiting for PVC '${REPLICA_PVC}' to be fully removed..."
    kubectl wait \
        --for=delete \
        "pvc/${REPLICA_PVC}" \
        -n "${NAMESPACE}" \
        --timeout=60s || true
else
    log "PVC '${REPLICA_PVC}' not present, skipping."
fi

if kubectl get secret "${REPLICA_SECRET}" -n "${NAMESPACE}" >/dev/null 2>&1; then
    log "Deleting Secret '${REPLICA_SECRET}'..."
    kubectl delete secret "${REPLICA_SECRET}" \
        -n "${NAMESPACE}" \
        --ignore-not-found
else
    log "Secret '${REPLICA_SECRET}' not present, skipping."
fi

###############################################################################
# Minikube's default hostpath-provisioner keys its on-disk storage directory
# by NAMESPACE + PVC NAME, not by the PV's own unique UUID. Confirmed live:
# despite the StorageClass's reclaimPolicy being "Delete" and Kubernetes
# reporting a fresh PV/PVC object on every run, the actual host directory
# under /tmp/hostpath-provisioner/<namespace>/<pvc-name>/ is NEVER wiped --
# it accumulated 4000+ relay-bin files across many prior runs. This caused
# a "fresh" replica to boot against leftover mysql.slave_master_info state
# and skip applying its new MYSQL_ROOT_PASSWORD entirely (MySQL only applies
# that env var on a genuinely empty data directory). `kubectl delete pvc`
# alone is therefore NOT sufficient to get a clean slate on this storage
# backend -- the host directory must be removed directly.
#
# Best-effort: only runs if `minikube` is on PATH and its VM is reachable.
# Safe to skip in non-Minikube environments (a real cloud StorageClass with
# a working Delete reclaim policy doesn't need this).
###############################################################################

if command -v minikube >/dev/null 2>&1 && [[ "$(kubectl config current-context 2>/dev/null)" == minikube* ]]; then
    HOSTPATH_DIR="/tmp/hostpath-provisioner/${NAMESPACE}/${REPLICA_PVC}"
    log "Wiping stale hostpath-provisioner directory (Minikube-specific): ${HOSTPATH_DIR}"
    minikube ssh -- sudo rm -rf "${HOSTPATH_DIR}" || \
        log "WARNING: could not reach Minikube to wipe ${HOSTPATH_DIR} -- if the next run_replication.sh shows replication auto-starting from stale state at boot, remove it manually."
else
    log "kubectl is not pointed at minikube -- skipping hostpath-provisioner cleanup (k3s local-path and cloud volumes are removed with their PVC)."
fi

log "Standalone MySQL async replica teardown complete."
log "PXC (${PXC_CLUSTER_NAME}) was not touched."
