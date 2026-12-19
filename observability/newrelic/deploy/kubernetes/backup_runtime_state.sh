#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="${HOME}/platform-orchestration-next"

TIMESTAMP="$(date +%Y%m%d-%H%M%S)"

SNAPSHOT_DIR="${ROOT_DIR}/evidence/newrelic/${TIMESTAMP}"

NAMESPACE="newrelic"
HELM_RELEASE="newrelic-bundle"

mkdir -p "${SNAPSHOT_DIR}"

echo "======================================"
echo " BACKUP NEW RELIC RUNTIME STATE"
echo "======================================"

echo
echo "[INFO] Snapshot directory"
echo "${SNAPSHOT_DIR}"

############################################
# STEP 1 — Validate cluster access
############################################

echo
echo "[STEP 1] Validate Kubernetes API"
echo

kubectl cluster-info >/dev/null

echo "[OK] Kubernetes API reachable"

############################################
# STEP 2 — Capture namespace resources
############################################

echo
echo "[STEP 2] Capture namespace resources"
echo

RESOURCE_TYPES=(
    deployments
    daemonsets
    statefulsets
    services
    configmaps
    secrets
    serviceaccounts
    roles
    rolebindings
    pods
)

for resource_type in "${RESOURCE_TYPES[@]}"
do
    kubectl get "${resource_type}" \
        -n "${NAMESPACE}" \
        -o yaml \
        > "${SNAPSHOT_DIR}/${resource_type}.yaml" \
        2>/dev/null || true
done

echo "[OK] Namespace resources captured"

############################################
# STEP 3 — Capture Helm release state
############################################

echo
echo "[STEP 3] Capture Helm release state"
echo

if helm status "${HELM_RELEASE}" \
    -n "${NAMESPACE}" >/dev/null 2>&1
then
    helm status "${HELM_RELEASE}" \
        -n "${NAMESPACE}" \
        > "${SNAPSHOT_DIR}/helm-status.txt"

    helm get values "${HELM_RELEASE}" \
        -n "${NAMESPACE}" \
        > "${SNAPSHOT_DIR}/helm-values.yaml"

    helm get manifest "${HELM_RELEASE}" \
        -n "${NAMESPACE}" \
        > "${SNAPSHOT_DIR}/helm-manifest.yaml"

    echo "[OK] Helm state captured"
else
    echo "[WARN] Helm release not found"
fi

############################################
# STEP 4 — Capture pod state
############################################

echo
echo "[STEP 4] Capture pod state"
echo

kubectl get pods \
    -n "${NAMESPACE}" \
    -o wide \
    > "${SNAPSHOT_DIR}/pods.txt"

kubectl describe pods \
    -n "${NAMESPACE}" \
    > "${SNAPSHOT_DIR}/pods-describe.txt"

echo "[OK] Pod state captured"

############################################
# STEP 5 — Capture events
############################################

echo
echo "[STEP 5] Capture events"
echo

kubectl get events \
    -n "${NAMESPACE}" \
    --sort-by=.metadata.creationTimestamp \
    > "${SNAPSHOT_DIR}/events.txt"

echo "[OK] Events captured"

############################################
# STEP 6 — Capture daemonsets
############################################

echo
echo "[STEP 6] Capture daemonsets"
echo

kubectl get daemonsets \
    -n "${NAMESPACE}" \
    -o wide \
    > "${SNAPSHOT_DIR}/daemonsets.txt"

echo "[OK] Daemonsets captured"

############################################
# STEP 7 — Capture webhook configuration
############################################

echo
echo "[STEP 7] Capture webhook configuration"
echo

kubectl get mutatingwebhookconfiguration \
    newrelic-bundle-nri-metadata-injection \
    -o yaml \
    > "${SNAPSHOT_DIR}/mutatingwebhookconfiguration.yaml" \
    2>/dev/null || true

echo "[OK] Webhook configuration captured"

############################################
# STEP 8 — Capture pod logs
############################################

echo
echo "[STEP 8] Capture pod logs"
echo

mkdir -p "${SNAPSHOT_DIR}/logs"

kubectl get pods \
    -n "${NAMESPACE}" \
    -o name | while read -r pod
do
    pod_name="$(basename "${pod}")"

    kubectl logs \
        -n "${NAMESPACE}" \
        "${pod_name}" \
        --all-containers=true \
        > "${SNAPSHOT_DIR}/logs/${pod_name}.log" \
        2>/dev/null || true
done

echo "[OK] Pod logs captured"

############################################
# STEP 9 — Final validation
############################################

echo
echo "[STEP 9] Final validation"
echo

find "${SNAPSHOT_DIR}" -type f | sort

echo
echo "======================================"
echo " NEW RELIC RUNTIME STATE BACKUP COMPLETE"
echo "======================================"
