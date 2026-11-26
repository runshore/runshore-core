#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
cd "${ROOT_DIR}"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
PMM_ENV="${ROOT_DIR}/shared/env/pmm.env"

[[ -f "${PLATFORM_ENV}" ]] || { echo "[ERROR] Missing ${PLATFORM_ENV}"; exit 1; }
[[ -f "${PMM_ENV}" ]] || { echo "[ERROR] Missing ${PMM_ENV}"; exit 1; }

source "${PLATFORM_ENV}"
source "${PMM_ENV}"

PMM_NAMESPACE="${PMM_NAMESPACE:-pmm}"
PMM_CLIENT_NAME="${PMM_CLIENT_NAME:-pmm-client}"
PMM_CLIENT_IMAGE="${PMM_CLIENT_IMAGE:-percona/pmm-client:3}"
PMM_SERVER_SERVICE="${PMM_SERVER_SERVICE:-monitoring-service}"
PMM_SERVER_ADDRESS="${PMM_SERVER_ADDRESS:-${PMM_SERVER_SERVICE}.${PMM_NAMESPACE}.svc.cluster.local:443}"
PMM_CLIENT_SECRET="${PMM_CLIENT_SECRET:-pmm-client-credentials}"
PMM_CLIENT_PVC="${PMM_CLIENT_PVC:-pmm-client-storage}"
PMM_CLIENT_STORAGE_SIZE="${PMM_CLIENT_STORAGE_SIZE:-1Gi}"
PMM_CLIENT_STORAGE_MODE="${PMM_CLIENT_STORAGE_MODE:-auto}"
PMM_CLIENT_STORAGE_CLASS="${PMM_CLIENT_STORAGE_CLASS:-}"
PMM_CLIENT_READY_TIMEOUT="${PMM_CLIENT_READY_TIMEOUT:-300s}"
REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"

echo
echo "=================================================="
echo " PMM KUBERNETES CLIENT DEPLOYMENT"
echo "=================================================="

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

kubectl get --raw='/readyz' \
    --request-timeout="${REQUEST_TIMEOUT}" \
    >/dev/null

echo "[OK] Kubernetes API reachable"

PHASE="$(kubectl get namespace "${PMM_NAMESPACE}" \
    -o jsonpath='{.status.phase}' 2>/dev/null || true)"

[[ "${PHASE}" == "Active" ]] || {
    echo "[ERROR] Namespace ${PMM_NAMESPACE} is not Active: ${PHASE:-missing}"
    exit 1
}

echo "[OK] Namespace ${PMM_NAMESPACE} is Active"
echo "[INFO] PMM Server address: ${PMM_SERVER_ADDRESS}"

echo "[STEP 1] Validate PMM Server"

kubectl rollout status statefulset/pmm \
    -n "${PMM_NAMESPACE}" \
    --timeout="${PMM_CLIENT_READY_TIMEOUT}"

kubectl wait --for=condition=Ready pod/pmm-0 \
    -n "${PMM_NAMESPACE}" \
    --timeout="${PMM_CLIENT_READY_TIMEOUT}"

kubectl get svc "${PMM_SERVER_SERVICE}" \
    -n "${PMM_NAMESPACE}" >/dev/null

echo "[OK] PMM Server is Ready"

echo "[STEP 2] Resolve PMM administrator credentials"

PMM_PASSWORD="$(
    kubectl get secret pmm-secret \
        -n "${PMM_NAMESPACE}" \
        -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' |
        base64 --decode
)"

[[ -n "${PMM_PASSWORD}" ]] || {
    echo "[ERROR] pmm-secret does not contain PMM_ADMIN_PASSWORD"
    exit 1
}

kubectl create secret generic "${PMM_CLIENT_SECRET}" \
    -n "${PMM_NAMESPACE}" \
    --from-literal=PMM_AGENT_SERVER_USERNAME="${PMM_ADMIN_USER:-admin}" \
    --from-literal=PMM_AGENT_SERVER_PASSWORD="${PMM_PASSWORD}" \
    --dry-run=client -o yaml | kubectl apply -f -

unset PMM_PASSWORD

echo "[OK] PMM client credentials secret converged"

echo "[STEP 3] Converge PMM Client storage"

STORAGE_CLASS=""

if [[ -n "${PMM_CLIENT_STORAGE_CLASS}" ]]
then
    STORAGE_CLASS="${PMM_CLIENT_STORAGE_CLASS}"
    echo "[OK] Configured StorageClass: ${STORAGE_CLASS}"
elif [[ "${PMM_CLIENT_STORAGE_MODE}" != "emptydir" ]]
then
    STORAGE_CLASS="$(
        kubectl get storageclass \
            -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}{"\n"}{end}' 2>/dev/null |
        awk -F '\t' '$2 == "true" {print $1; exit}'
    )"

    # Kubernetes also historically used the beta annotation.
    if [[ -z "${STORAGE_CLASS}" ]]
    then
        STORAGE_CLASS="$(
            kubectl get storageclass \
                -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.metadata.annotations.storageclass\.beta\.kubernetes\.io/is-default-class}{"\n"}{end}' 2>/dev/null |
            awk -F '\t' '$2 == "true" {print $1; exit}'
        )"
    fi
fi

if [[ -n "${STORAGE_CLASS}" ]]
then
    echo "[OK] Default StorageClass: ${STORAGE_CLASS}"

    cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: ${PMM_CLIENT_PVC}
  namespace: ${PMM_NAMESPACE}
spec:
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: ${PMM_CLIENT_STORAGE_SIZE}
  storageClassName: ${STORAGE_CLASS}
EOF

    STORAGE_MODE="pvc"
else
    if [[ "${PMM_CLIENT_STORAGE_MODE}" == "pvc" ]]
    then
        echo "[ERROR] PMM_CLIENT_STORAGE_MODE=pvc but no StorageClass is available"
        kubectl get storageclass -o wide || true
        exit 1
    fi

    echo "[WARN] No default StorageClass available"
    echo "[INFO] Using emptyDir for portable Kubernetes operation"
    kubectl delete pvc "${PMM_CLIENT_PVC}" \
        -n "${PMM_NAMESPACE}" \
        --ignore-not-found >/dev/null 2>&1 || true
    STORAGE_MODE="emptydir"
fi

echo "[STEP 4] Converge PMM Client Deployment"

if [[ "${STORAGE_MODE}" == "pvc" ]]
then
    STORAGE_YAML="
      volumes:
      - name: pmm-client-storage
        persistentVolumeClaim:
          claimName: ${PMM_CLIENT_PVC}"
else
    STORAGE_YAML="
      volumes:
      - name: pmm-client-storage
        emptyDir: {}"
fi

# Percona's documented Kubernetes deployment mounts writable storage at
# /usr/local/percona/pmm/tmp and uses config/pmm-agent.yaml.
# An initContainer fixes ownership to the PMM client UID/GID before setup.
cat <<EOF | kubectl apply -f -
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ${PMM_CLIENT_NAME}
  namespace: ${PMM_NAMESPACE}
  labels:
    app.kubernetes.io/name: pmm-client
    app.kubernetes.io/component: pmm-client
spec:
  replicas: 1
  strategy:
    type: Recreate
  selector:
    matchLabels:
      app.kubernetes.io/name: pmm-client
  template:
    metadata:
      labels:
        app.kubernetes.io/name: pmm-client
        app.kubernetes.io/component: pmm-client
    spec:
      initContainers:
      - name: set-tmp-permissions
        image: busybox:1.36
        command:
        - sh
        - -c
        - chown -R 1002:0 /usr/local/percona/pmm/tmp && chmod -R u+rwX,g+rwX /usr/local/percona/pmm/tmp
        securityContext:
          runAsUser: 0
        volumeMounts:
        - name: pmm-client-storage
          mountPath: /usr/local/percona/pmm/tmp
      containers:
      - name: pmm-client
        image: ${PMM_CLIENT_IMAGE}
        imagePullPolicy: IfNotPresent
        env:
        - name: PMM_AGENT_SERVER_ADDRESS
          value: "${PMM_SERVER_ADDRESS}"
        - name: PMM_AGENT_SERVER_USERNAME
          valueFrom:
            secretKeyRef:
              name: ${PMM_CLIENT_SECRET}
              key: PMM_AGENT_SERVER_USERNAME
        - name: PMM_AGENT_SERVER_PASSWORD
          valueFrom:
            secretKeyRef:
              name: ${PMM_CLIENT_SECRET}
              key: PMM_AGENT_SERVER_PASSWORD
        - name: PMM_AGENT_SERVER_INSECURE_TLS
          value: "1"
        - name: PMM_AGENT_SETUP
          value: "1"
        - name: PMM_AGENT_SETUP_FORCE
          value: "1"
        - name: PMM_AGENT_CONFIG_FILE
          value: "config/pmm-agent.yaml"
        readinessProbe:
          exec:
            command:
            - sh
            - -c
            - pmm-admin status >/dev/null 2>&1
          initialDelaySeconds: 15
          periodSeconds: 10
          timeoutSeconds: 10
          failureThreshold: 18
        livenessProbe:
          # PMM Client 3.x does not provide a "pmm-agent status"
          # command. Use the validated pmm-admin status command,
          # which returns exit 0 while the PMM Client is registered
          # and connected to PMM Server.
          exec:
            command:
            - sh
            - -c
            - pmm-admin status >/dev/null 2>&1
          initialDelaySeconds: 30
          periodSeconds: 30
          timeoutSeconds: 10
          failureThreshold: 5
        volumeMounts:
        - name: pmm-client-storage
          mountPath: /usr/local/percona/pmm/tmp
${STORAGE_YAML}
EOF

echo "[OK] PMM Client Deployment converged"

echo "[STEP 5] Wait for PMM Client"

kubectl rollout status deployment/"${PMM_CLIENT_NAME}" \
    -n "${PMM_NAMESPACE}" \
    --timeout="${PMM_CLIENT_READY_TIMEOUT}"

PMM_CLIENT_POD="$(
    kubectl get pods \
        -n "${PMM_NAMESPACE}" \
        -l app.kubernetes.io/name=pmm-client \
        -o jsonpath='{.items[0].metadata.name}'
)"

[[ -n "${PMM_CLIENT_POD}" ]] || {
    echo "[ERROR] PMM Client pod not found"
    exit 1
}

kubectl wait --for=condition=Ready \
    "pod/${PMM_CLIENT_POD}" \
    -n "${PMM_NAMESPACE}" \
    --timeout="${PMM_CLIENT_READY_TIMEOUT}"

echo "[OK] PMM Client pod ${PMM_CLIENT_POD} is Ready"

echo "[STEP 6] Validate PMM Client registration"

if ! kubectl exec -n "${PMM_NAMESPACE}" "${PMM_CLIENT_POD}" -- pmm-admin status
then
    echo "[ERROR] PMM Client is running but is not registered/connected"
    kubectl logs -n "${PMM_NAMESPACE}" "${PMM_CLIENT_POD}" --tail=100 || true
    exit 1
fi

echo "[STEP 7] Verify PMM Client node"

kubectl exec -n "${PMM_NAMESPACE}" "${PMM_CLIENT_POD}" -- pmm-admin list

echo
echo "=================================================="
echo " PMM CLIENT CONVERGED"
echo "=================================================="
echo "[OK] PMM Client registered and connected to PMM Server"
