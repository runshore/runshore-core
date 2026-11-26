#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

cd "${ROOT_DIR}"

KUBE_CONTEXT="${KUBE_CONTEXT:-minikube}"

POSTGRES_NAMESPACE="${POSTGRES_NAMESPACE:-postgres}"
SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"

COLLECTOR_NAME="${POSTGRES_SPLUNK_METRICS_COLLECTOR:-postgres-splunk-otel-metrics}"

SPLUNK_SERVICE="${SPLUNK_SERVICE:-splunk-s1-standalone-service}"
SPLUNK_RUNTIME_SECRET="${SPLUNK_RUNTIME_SECRET:-splunk-s1-standalone-secret-v1}"

COLLECTOR_IMAGE="${POSTGRES_SPLUNK_OTEL_IMAGE:-quay.io/signalfx/splunk-otel-collector:0.157.0}"

RECONCILE_TIMEOUT="${POSTGRES_SPLUNK_METRICS_TIMEOUT:-300}"

kubectl_cmd() {
    kubectl --context="${KUBE_CONTEXT}" "$@"
}

usage() {
    cat <<USAGE

==================================================
 POSTGRESQL -> SPLUNK METRICS
==================================================

Usage:
  $0 <function>

Functions:
  prerequisites   Validate Kubernetes resources
  discover        Discover CNPG PostgreSQL and Splunk
  configure       Converge OTel Collector
  reconcile       Wait for collector readiness
  validate        Validate PostgreSQL metrics flow
  reset           Remove metrics collector
  all             Run complete workflow

USAGE
}

source "${ROOT_DIR}/platform/lib/cnpg_main_cluster.sh"  # dbplat-cnpg-main-cluster: PITR clones are not counted
get_cnpg_cluster() {
    local count

    local main
    main="$(CNPG_KUBECTL=kubectl_cmd cnpg_main_clusters "${POSTGRES_NAMESPACE}")"
    count="$(grep -c . <<<"${main}" || true)"

    if [[ "${count}" != "1" ]]; then
        echo "[ERROR] Expected exactly one CNPG Cluster; found ${count} (PITR clones not counted)"
        kubectl_cmd get cluster \
            -n "${POSTGRES_NAMESPACE}" \
            -o wide || true
        return 1
    fi

    awk '{print $2}' <<<"${main}"
}

get_splunk_pod() {
    local pod

    pod="$(
        kubectl_cmd get pods \
            -n "${SPLUNK_NAMESPACE}" \
            -l "app.kubernetes.io/instance=splunk-s1" \
            --field-selector=status.phase=Running \
            -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true
    )"

    if [[ -n "${pod}" ]]; then
        printf '%s\n' "${pod}"
        return 0
    fi

    pod="$(
        kubectl_cmd get pods \
            -n "${SPLUNK_NAMESPACE}" \
            --field-selector=status.phase=Running \
            -o name 2>/dev/null |
        sed 's#^pod/##' |
        grep '^splunk-' |
        head -n1 || true
    )"

    printf '%s\n' "${pod}"
}

get_hec_service() {
    kubectl_cmd get svc \
        -n "${SPLUNK_NAMESPACE}" \
        "${SPLUNK_SERVICE}" \
        -o jsonpath='{.metadata.name}'
}

get_hec_token() {
    local token

    token="$(
        kubectl_cmd get secret \
            "${SPLUNK_RUNTIME_SECRET}" \
            -n "${SPLUNK_NAMESPACE}" \
            -o jsonpath='{.data.hec_token}' 2>/dev/null |
        base64 --decode
    )"

    [[ -n "${token}" ]] || {
        echo "[ERROR] HEC token is empty or unavailable"
        return 1
    }

    printf '%s' "${token}"
}

prerequisites() {
    echo
    echo "[STEP 1] Validate prerequisites"

    command -v kubectl >/dev/null 2>&1 || {
        echo "[ERROR] kubectl unavailable"
        return 1
    }

    kubectl_cmd get --raw='/readyz' >/dev/null

    kubectl_cmd get namespace "${POSTGRES_NAMESPACE}" >/dev/null
    kubectl_cmd get namespace "${SPLUNK_NAMESPACE}" >/dev/null

    local cluster
    cluster="$(get_cnpg_cluster)"

    kubectl_cmd get svc \
        "${SPLUNK_SERVICE}" \
        -n "${SPLUNK_NAMESPACE}" >/dev/null

    kubectl_cmd get secret \
        "${SPLUNK_RUNTIME_SECRET}" \
        -n "${SPLUNK_NAMESPACE}" >/dev/null

    echo "[OK] Kubernetes API reachable"
    echo "[OK] CNPG Cluster: ${cluster}"
    echo "[OK] Splunk HEC service: ${SPLUNK_SERVICE}"
    echo "[OK] Splunk runtime Secret available"
}

discover() {
    echo
    echo "[STEP 2] Discover PostgreSQL and Splunk"

    local cluster
    local splunk_pod
    local service
    local token

    cluster="$(get_cnpg_cluster)"
    splunk_pod="$(get_splunk_pod)"
    service="$(get_hec_service)"
    token="$(get_hec_token)"

    unset token

    [[ -n "${splunk_pod}" ]] || {
        echo "[ERROR] No running Splunk Pod discovered"
        kubectl_cmd get pods -n "${SPLUNK_NAMESPACE}" -o wide || true
        return 1
    }

    echo "[OK] CNPG Cluster: ${cluster}"
    echo "[OK] Splunk Pod: ${splunk_pod}"
    echo "[OK] Splunk HEC service: ${service}"

    echo
    echo "[INFO] PostgreSQL monitoring configuration:"

    kubectl_cmd get cluster "${cluster}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.spec.monitoring}' |
    jq .

    echo
    echo "[INFO] PostgreSQL pods:"

    kubectl_cmd get pods \
        -n "${POSTGRES_NAMESPACE}" \
        -l "cnpg.io/cluster=${cluster}" \
        -o wide

    echo
    echo "[INFO] PostgreSQL metrics endpoints:"

    kubectl_cmd get pods \
        -n "${POSTGRES_NAMESPACE}" \
        -l "cnpg.io/cluster=${cluster}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.status.podIP}{":9187"}{"\n"}{end}'
}

configure() {
    echo
    echo "[STEP 3] Configure Splunk OpenTelemetry Collector"

    local cluster
    local hec_endpoint
    local token

    cluster="$(get_cnpg_cluster)"
    hec_endpoint="https://${SPLUNK_SERVICE}.${SPLUNK_NAMESPACE}.svc.cluster.local:8088/services/collector"

    source "${ROOT_DIR}/observability/splunk/lib/ensure_splunk_hec_token.sh"
    ensure_splunk_hec_token postgres_metrics_hec_token postgres_metrics >/dev/null
    token="${_splunk_hec_token_result}"

    cat <<MANIFEST | kubectl_cmd apply -f -
apiVersion: v1
kind: ServiceAccount
metadata:
  name: ${COLLECTOR_NAME}
  namespace: ${SPLUNK_NAMESPACE}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: ${COLLECTOR_NAME}
  namespace: ${POSTGRES_NAMESPACE}
rules:
  - apiGroups: [""]
    resources: ["pods"]
    verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: ${COLLECTOR_NAME}
  namespace: ${POSTGRES_NAMESPACE}
subjects:
  - kind: ServiceAccount
    name: ${COLLECTOR_NAME}
    namespace: ${SPLUNK_NAMESPACE}
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: ${COLLECTOR_NAME}
---
apiVersion: v1
kind: Secret
metadata:
  name: ${COLLECTOR_NAME}-hec
  namespace: ${SPLUNK_NAMESPACE}
type: Opaque
stringData:
  SPLUNK_HEC_TOKEN: "${token}"
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: ${COLLECTOR_NAME}
  namespace: ${SPLUNK_NAMESPACE}
data:
  collector.yaml: |
    receivers:
      prometheus:
        config:
          scrape_configs:
            - job_name: cloudnativepg-postgresql
              scrape_interval: 15s
              scrape_timeout: 10s
              metrics_path: /metrics
              scheme: http

              kubernetes_sd_configs:
                - role: pod
                  namespaces:
                    names:
                      - ${POSTGRES_NAMESPACE}

              relabel_configs:
                - source_labels:
                    - __meta_kubernetes_namespace
                    - __meta_kubernetes_pod_label_cnpg_io_cluster
                  separator: ";"
                  regex: "${POSTGRES_NAMESPACE};${cluster}"
                  action: keep

                - source_labels:
                    - __meta_kubernetes_pod_container_port_name
                  regex: metrics
                  action: keep

                - source_labels:
                    - __meta_kubernetes_pod_name
                  target_label: pod

                - source_labels:
                    - __meta_kubernetes_namespace
                  target_label: namespace

                - source_labels:
                    - __meta_kubernetes_pod_label_cnpg_io_cluster
                  target_label: cnpg_cluster

    processors:
      memory_limiter:
        check_interval: 5s
        limit_percentage: 80
        spike_limit_percentage: 25

      batch:
        timeout: 10s

    exporters:
      splunk_hec/metrics:
        endpoint: ${hec_endpoint}
        token: \${env:SPLUNK_HEC_TOKEN}
        index: postgres_metrics
        source: postgresql
        sourcetype: postgresql:metrics
        timeout: 10s
        tls:
          insecure_skip_verify: true

    extensions:
      health_check:
        endpoint: 0.0.0.0:13133

    service:
      extensions:
        - health_check

      pipelines:
        metrics:
          receivers:
            - prometheus
          processors:
            - memory_limiter
            - batch
          exporters:
            - splunk_hec/metrics
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ${COLLECTOR_NAME}
  namespace: ${SPLUNK_NAMESPACE}
spec:
  replicas: 1
  strategy:
    type: Recreate
  selector:
    matchLabels:
      app: ${COLLECTOR_NAME}
  template:
    metadata:
      labels:
        app: ${COLLECTOR_NAME}
    spec:
      serviceAccountName: ${COLLECTOR_NAME}
      containers:
        - name: collector
          image: ${COLLECTOR_IMAGE}
          imagePullPolicy: IfNotPresent
          args:
            - --config=/etc/otel/collector.yaml
          env:
            - name: SPLUNK_HEC_TOKEN
              valueFrom:
                secretKeyRef:
                  name: ${COLLECTOR_NAME}-hec
                  key: SPLUNK_HEC_TOKEN
          ports:
            - name: health
              containerPort: 13133
          readinessProbe:
            httpGet:
              path: /
              port: health
            initialDelaySeconds: 10
            periodSeconds: 10
          livenessProbe:
            httpGet:
              path: /
              port: health
            initialDelaySeconds: 20
            periodSeconds: 20
          resources:
            requests:
              cpu: 50m
              memory: 128Mi
            limits:
              cpu: 500m
              memory: 512Mi
          volumeMounts:
            - name: config
              mountPath: /etc/otel
              readOnly: true
      volumes:
        - name: config
          configMap:
            name: ${COLLECTOR_NAME}
MANIFEST

    unset token

    echo "[OK] Collector resources converged"
    echo "[OK] Existing Fluent Bit configuration untouched"
    echo "[OK] Existing PostgreSQL Cluster configuration untouched"
}

reconcile() {
    echo
    echo "[STEP 4] Wait for collector readiness"

    kubectl_cmd rollout status \
        deployment/"${COLLECTOR_NAME}" \
        -n "${SPLUNK_NAMESPACE}" \
        --timeout="${RECONCILE_TIMEOUT}s"

    echo "[OK] Collector deployment ready"
}

validate() {
    echo
    echo "[STEP 5] Validate PostgreSQL metrics"

    local cluster
    cluster="$(get_cnpg_cluster)"

    kubectl_cmd get deployment \
        "${COLLECTOR_NAME}" \
        -n "${SPLUNK_NAMESPACE}"

    echo
    echo "[INFO] Collector logs:"

    kubectl_cmd logs \
        -n "${SPLUNK_NAMESPACE}" \
        deployment/"${COLLECTOR_NAME}" \
        --tail=100 |
    grep -Ei 'cloudnativepg|prometheus|splunk|metric|error|warn' || true

    echo
    echo "[INFO] PostgreSQL metrics endpoint:"

    local pod
    pod="$(
        kubectl_cmd get pods \
            -n "${POSTGRES_NAMESPACE}" \
            -l "cnpg.io/cluster=${cluster}" \
            -o jsonpath='{.items[0].metadata.name}'
    )"

    kubectl_cmd exec \
        -n "${POSTGRES_NAMESPACE}" \
        "${pod}" \
        -- sh -c 'wget -qO- http://127.0.0.1:9187/metrics | head -20' ||
    kubectl_cmd exec \
        -n "${POSTGRES_NAMESPACE}" \
        "${pod}" \
        -- sh -c 'curl -fsS http://127.0.0.1:9187/metrics | head -20'

    echo
    echo "[OK] PostgreSQL metrics endpoint is responding"
}

reset() {
    echo
    echo "=================================================="
    echo " RESET POSTGRESQL -> SPLUNK METRICS"
    echo "=================================================="

    kubectl_cmd delete deployment \
        "${COLLECTOR_NAME}" \
        -n "${SPLUNK_NAMESPACE}" \
        --ignore-not-found=true

    kubectl_cmd delete configmap \
        "${COLLECTOR_NAME}" \
        -n "${SPLUNK_NAMESPACE}" \
        --ignore-not-found=true

    kubectl_cmd delete secret \
        "${COLLECTOR_NAME}-hec" \
        -n "${SPLUNK_NAMESPACE}" \
        --ignore-not-found=true

    kubectl_cmd delete rolebinding \
        "${COLLECTOR_NAME}" \
        -n "${POSTGRES_NAMESPACE}" \
        --ignore-not-found=true

    kubectl_cmd delete role \
        "${COLLECTOR_NAME}" \
        -n "${POSTGRES_NAMESPACE}" \
        --ignore-not-found=true

    kubectl_cmd delete serviceaccount \
        "${COLLECTOR_NAME}" \
        -n "${SPLUNK_NAMESPACE}" \
        --ignore-not-found=true

    echo
    echo "[OK] PostgreSQL metrics collector removed"
    echo "[OK] PostgreSQL configuration untouched"
    echo "[OK] PostgreSQL Fluent Bit log pipeline untouched"
    echo "[OK] Splunk deployment untouched"
}

all() {
    prerequisites
    discover
    configure
    reconcile
    validate
}

main() {
    case "${1:-}" in
        prerequisites) prerequisites ;;
        discover) discover ;;
        configure) configure ;;
        reconcile) reconcile ;;
        validate) validate ;;
        reset) reset ;;
        all) all ;;
        ""|-h|--help) usage ;;
        *)
            echo "[ERROR] Unknown function: $1"
            usage
            return 1
            ;;
    esac
}

main "$@"
