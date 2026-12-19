#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

# dbplat-disk-check: VALIDATE fails if a Kubernetes node disk is almost full
source "${ROOT_DIR}/platform/lib/k8s_disk_check.sh"
dbplat_check_node_disk || { echo "[FAIL] Kubernetes node disk almost full -- see above"; exit 1; }

cd "${ROOT_DIR}"
source "${ROOT_DIR}/shared/env/platform.env"

NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
TARGET_SIZE="${MONGODB_REPLICA_SIZE:-3}"
REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"

echo
echo "=================================================="
echo " VALIDATE MONGODB PLATFORM"
echo "=================================================="

echo
echo "[STEP 1] Validate tooling and Kubernetes API"

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

command -v jq >/dev/null 2>&1 || {
    echo "[ERROR] jq unavailable"
    exit 1
}

kubectl get --raw='/readyz' \
    --request-timeout="${REQUEST_TIMEOUT}" \
    >/dev/null

echo "[OK] Kubernetes API reachable"

echo
echo "[STEP 2] Validate PSMDB operator"

kubectl rollout status deployment/psmdb-operator \
    -n "${NAMESPACE}" \
    --timeout=300s

echo "[OK] PSMDB operator ready"

echo
echo "[STEP 3] Validate MongoDB custom resource"

PSMDB_NAME="$(
    kubectl get psmdb \
        -n "${NAMESPACE}" \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

if [[ -z "${PSMDB_NAME}" ]]
then
    echo "[ERROR] MongoDB PSMDB custom resource absent"
    exit 1
fi

echo "[OK] MongoDB CR available: ${PSMDB_NAME}"

# dbplat-cr-state: the operator's own verdict must be "ready" -- the same rule as
# PostgreSQL ("Cluster in healthy state") and MySQL (pxc "ready"). Waits up to
# MONGODB_STATE_TIMEOUT seconds (180) while it is still initializing; "error" that
# does not clear fails with the operator's message (e.g. users not created).
STATE_TIMEOUT="${MONGODB_STATE_TIMEOUT:-180}"
STATE_START="${SECONDS}"
while true
do
    CR_STATE="$(
        kubectl get psmdb "${PSMDB_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.status.state}' \
            --request-timeout="${REQUEST_TIMEOUT}" \
            2>/dev/null || true
    )"
    [[ "${CR_STATE}" == "ready" ]] && break
    if (( SECONDS - STATE_START >= STATE_TIMEOUT ))
    then
        echo "[ERROR] MongoDB CR state is '${CR_STATE:-unknown}', not ready (waited ${STATE_TIMEOUT} s)"
        CR_MSG="$(kubectl get psmdb "${PSMDB_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.message}' 2>/dev/null || true)"
        [[ -n "${CR_MSG}" ]] && echo "        operator message: ${CR_MSG}"
        kubectl get psmdb "${PSMDB_NAME}" -n "${NAMESPACE}" \
            -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.reason} {.message}{"\n"}{end}' \
            2>/dev/null | tail -5 | sed 's/^/        /' || true
        exit 1
    fi
    echo "[INFO] MongoDB CR state: ${CR_STATE:-unknown} -- waiting for ready"
    sleep 10
done
echo "[OK] MongoDB CR state: ready"

echo
echo "[STEP 4] Validate ready MongoDB members"

READY="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/component=mongod \
        -o json |
    jq '[
        .items[]
        | select(
            any(
                .status.conditions[]?;
                .type == "Ready" and .status == "True"
            )
        )
    ] | length'
)"

if (( READY != TARGET_SIZE ))
then
    echo "[ERROR] MongoDB ready members ${READY}/${TARGET_SIZE}"
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/component=mongod \
        -o wide
    exit 1
fi

echo "[OK] MongoDB ready members ${READY}/${TARGET_SIZE}"

echo
echo "[STEP 5] Validate distinct-node placement"

DISTINCT_NODES="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/component=mongod \
        -o json |
    jq -r '
        .items[]
        | select(
            any(
                .status.conditions[]?;
                .type == "Ready" and .status == "True"
            )
        )
        | .spec.nodeName
    ' |
    sort -u |
    grep -c . || true
)"

TOTAL_CLUSTER_NODES="$(kubectl get nodes --no-headers | wc -l | tr -d ' ')"

if (( DISTINCT_NODES != TARGET_SIZE ))
then
    if (( TOTAL_CLUSTER_NODES < TARGET_SIZE ))
    then
        # Real multi-node distribution is structurally impossible when the
        # cluster itself has fewer nodes than replicas (e.g. single-node
        # minikube) — this is expected here, not a fault. Matches
        # antiAffinityTopologyKey: "none" in manifests/values.yaml, which
        # deliberately disables the anti-affinity rule that would otherwise
        # make deployment itself impossible on a single node.
        echo "[WARN] MongoDB members span ${DISTINCT_NODES}/${TARGET_SIZE} nodes"
        echo "[WARN] Cluster has only ${TOTAL_CLUSTER_NODES} node(s) total —"
        echo "[WARN] true multi-node distribution isn't possible here."
        kubectl get pods \
            -n "${NAMESPACE}" \
            -l app.kubernetes.io/component=mongod \
            -o wide
    else
        echo "[ERROR] MongoDB members span ${DISTINCT_NODES}/${TARGET_SIZE} nodes"
        kubectl get pods \
            -n "${NAMESPACE}" \
            -l app.kubernetes.io/component=mongod \
            -o wide
        exit 1
    fi
else
    echo "[OK] MongoDB distributed across ${DISTINCT_NODES} nodes"
fi

echo
echo "[STEP 6] Validate persistent storage"

BOUND_PVCS="$(
    kubectl get pvc \
        -n "${NAMESPACE}" \
        -o json |
    jq '[.items[] | select(.status.phase == "Bound")] | length'
)"

if (( BOUND_PVCS < TARGET_SIZE ))
then
    echo "[ERROR] Bound MongoDB PVCs ${BOUND_PVCS}; expected at least ${TARGET_SIZE}"
    kubectl get pvc -n "${NAMESPACE}" -o wide
    exit 1
fi

echo "[OK] Bound PVCs: ${BOUND_PVCS}"

echo
echo "[STEP 7] Platform evidence"

kubectl get psmdb -n "${NAMESPACE}" -o wide
echo
kubectl get pods \
    -n "${NAMESPACE}" \
    -l app.kubernetes.io/component=mongod \
    -o wide
echo
kubectl get pvc -n "${NAMESPACE}" -o wide
echo
kubectl get svc -n "${NAMESPACE}"

echo
echo "[OK] MongoDB platform validation complete"
