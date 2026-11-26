#!/usr/bin/env bash
# dbplat-count-no-crd: a missing operator (no CRD) counts as 0 instead of a silent exit under pipefail
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../../platform/lib/helm_compat.sh"

set -Eeuo pipefail

###############################################################################
# REPOSITORY ROOT
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

while [[ ! -f "${SCRIPT_DIR}/.gitignore" && "${SCRIPT_DIR}" != "/" ]]
do
    SCRIPT_DIR="$(dirname "${SCRIPT_DIR}")"
done

ROOT_DIR="${SCRIPT_DIR}"

if [[ ! -f "${ROOT_DIR}/.gitignore" ]]
then
    echo "[ERROR] Unable to determine repository root"
    exit 1
fi

cd "${ROOT_DIR}"

###############################################################################
# ENVIRONMENT
###############################################################################

source "${ROOT_DIR}/shared/env/platform.env"

if [[ -f "${ROOT_DIR}/shared/env/newrelic.env" ]]
then
    source "${ROOT_DIR}/shared/env/newrelic.env"
fi

###############################################################################
# CONFIGURATION
###############################################################################

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
NEWRELIC_RELEASE="${NEWRELIC_RELEASE:-newrelic-bundle}"

MONGODB_EXPORTER_NAME="${MONGODB_EXPORTER_NAME:-mongodb-newrelic-exporter}"
MONGODB_EXPORTER_IMAGE="${MONGODB_EXPORTER_IMAGE:-percona/mongodb_exporter:0.47}"
MONGODB_EXPORTER_PORT="${MONGODB_EXPORTER_PORT:-9216}"

MONGODB_MONITOR_SECRET_PREFIX="internal"

# dbplat-mongo-nr-status: the app shows Registration TRUE only from this
# marker, written at the very end after the scrape proof passes.
NR_STATE_DIR="${ROOT_DIR}/runtime/state/newrelic-registration"
NR_STATE_FILE="${NR_STATE_DIR}/mongodb-kubernetes.json"
mkdir -p "${NR_STATE_DIR}"
rm -f "${NR_STATE_FILE}"

ROLLOUT_TIMEOUT="${NEWRELIC_ROLLOUT_TIMEOUT:-180s}"

###############################################################################
# HEADER
###############################################################################

echo
echo "=================================================="
echo " REGISTER MONGODB INTO NEW RELIC"
echo "=================================================="

###############################################################################
# STEP 1 — VALIDATE TOOLING
###############################################################################

echo
echo "[STEP 1] Validate tooling"

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

command -v helm >/dev/null 2>&1 || {
    echo "[ERROR] helm unavailable"
    exit 1
}

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null

echo "[OK] Kubernetes API reachable"

###############################################################################
# STEP 2 — VALIDATE NEW RELIC
###############################################################################

echo
echo "[STEP 2] Validate New Relic deployment"

kubectl get namespace "${NEWRELIC_NAMESPACE}" >/dev/null 2>&1 || {
    echo "[ERROR] New Relic namespace does not exist: ${NEWRELIC_NAMESPACE}"
    echo "[ERROR] Deploy New Relic before registering MongoDB"
    exit 1
}

helm status "${NEWRELIC_RELEASE}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1 || {
        echo "[ERROR] New Relic Helm release unavailable:"
        echo "        ${NEWRELIC_NAMESPACE}/${NEWRELIC_RELEASE}"
        exit 1
    }

echo "[OK] New Relic deployment available"

###############################################################################
# STEP 3 — DISCOVER PSMDB
###############################################################################

echo
echo "[STEP 3] Discover MongoDB PSMDB cluster"

PSMDB_COUNT="$(
    { kubectl get psmdb -A \
        --no-headers 2>/dev/null || true; } |
    wc -l |
    tr -d ' '
)"

if [[ "${PSMDB_COUNT}" -ne 1 ]]
then
    echo "[ERROR] Expected exactly one PerconaServerMongoDB cluster"
    echo "[ERROR] Discovered: ${PSMDB_COUNT}"
    kubectl get psmdb -A || true
    exit 1
fi

MONGODB_NAMESPACE="$(
    kubectl get psmdb -A \
        -o jsonpath='{.items[0].metadata.namespace}'
)"

MONGODB_CLUSTER="$(
    kubectl get psmdb -A \
        -o jsonpath='{.items[0].metadata.name}'
)"

REPLICA_SET="$(
    kubectl get psmdb "${MONGODB_CLUSTER}" \
        -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.spec.replsets[0].name}'
)"

[[ -n "${MONGODB_NAMESPACE}" ]] || {
    echo "[ERROR] MongoDB namespace unavailable"
    exit 1
}

[[ -n "${MONGODB_CLUSTER}" ]] || {
    echo "[ERROR] MongoDB cluster unavailable"
    exit 1
}

[[ -n "${REPLICA_SET}" ]] || {
    echo "[ERROR] MongoDB replica set unavailable"
    exit 1
}

echo "[OK] MongoDB cluster : ${MONGODB_CLUSTER}"
echo "[OK] MongoDB namespace: ${MONGODB_NAMESPACE}"
echo "[OK] Replica set     : ${REPLICA_SET}"

###############################################################################
# STEP 4 — DISCOVER MONGODB SERVICE
###############################################################################

echo
echo "[STEP 4] Discover MongoDB service"

MONGODB_SERVICE="$(
    kubectl get svc \
        -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' |
    grep -- "-${REPLICA_SET}$" |
    head -1 || true
)"

[[ -n "${MONGODB_SERVICE}" ]] || {
    echo "[ERROR] MongoDB replica-set service unavailable"
    kubectl get svc -n "${MONGODB_NAMESPACE}"
    exit 1
}

MONGODB_HOST="${MONGODB_SERVICE}.${MONGODB_NAMESPACE}.svc.cluster.local"
MONGODB_PORT="27017"

echo "[OK] MongoDB endpoint: ${MONGODB_HOST}:${MONGODB_PORT}"

###############################################################################
# STEP 5 — DISCOVER MONITORING SECRET
###############################################################################

echo
echo "[STEP 5] Discover MongoDB cluster-monitor credentials"

MONGODB_USERS_SECRET="${MONGODB_MONITOR_SECRET_PREFIX}-${MONGODB_CLUSTER}-users"

kubectl get secret "${MONGODB_USERS_SECRET}" \
    -n "${MONGODB_NAMESPACE}" \
    >/dev/null 2>&1 || {
        echo "[ERROR] MongoDB users Secret unavailable:"
        echo "        ${MONGODB_NAMESPACE}/${MONGODB_USERS_SECRET}"
        exit 1
    }

MONITOR_USER_KEY="MONGODB_CLUSTER_MONITOR_USER_ESCAPED"
MONITOR_PASSWORD_KEY="MONGODB_CLUSTER_MONITOR_PASSWORD_ESCAPED"

MONITOR_USER_VALUE="$(
    kubectl get secret "${MONGODB_USERS_SECRET}" \
        -n "${MONGODB_NAMESPACE}" \
        -o "jsonpath={.data.${MONITOR_USER_KEY}}" |
    base64 -d
)"

if [[ -z "${MONITOR_USER_VALUE}" ]]; then
    echo "[ERROR] ${MONITOR_USER_KEY} unavailable or empty"
    exit 1
fi

MONITOR_PASSWORD_VALUE="$(
    kubectl get secret "${MONGODB_USERS_SECRET}" \
        -n "${MONGODB_NAMESPACE}" \
        -o "jsonpath={.data.${MONITOR_PASSWORD_KEY}}" |
    base64 -d
)"

if [[ -z "${MONITOR_PASSWORD_VALUE}" ]]; then
    echo "[ERROR] ${MONITOR_PASSWORD_KEY} unavailable or empty"
    unset MONITOR_USER_VALUE MONITOR_PASSWORD_VALUE
    exit 1
fi
unset MONITOR_USER_VALUE MONITOR_PASSWORD_VALUE

echo "[OK] MongoDB cluster-monitor credentials available"
echo "[INFO] Monitoring username: clusterMonitor"

###############################################################################
# STEP 6 — CONVERGE EXPORTER SECRET REFERENCE
###############################################################################

echo
echo "[STEP 6] Converge MongoDB exporter"

cat <<EOF_MANIFEST | kubectl apply -f -
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ${MONGODB_EXPORTER_NAME}
  namespace: ${MONGODB_NAMESPACE}
  labels:
    app.kubernetes.io/name: ${MONGODB_EXPORTER_NAME}
    app.kubernetes.io/component: mongodb-exporter
spec:
  replicas: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: ${MONGODB_EXPORTER_NAME}
  template:
    metadata:
      labels:
        app.kubernetes.io/name: ${MONGODB_EXPORTER_NAME}
        app.kubernetes.io/component: mongodb-exporter
    spec:
      containers:
        - name: mongodb-exporter
          image: ${MONGODB_EXPORTER_IMAGE}
          imagePullPolicy: IfNotPresent
          # The exporter image has no shell: run the exporter directly. It reads the monitor
          # login from MONGODB_USER / MONGODB_PASSWORD (no URL-encoding of the password).
          # dbplat-mongo-exporter-noshell
          args:
            - --mongodb.uri=mongodb://${MONGODB_HOST}:${MONGODB_PORT}/admin?authSource=admin&replicaSet=${REPLICA_SET}
            - --no-mongodb.direct-connect
            - --collector.replicasetstatus
            - --collector.replicasetconfig
            # dbplat-mongo-exporter-ss: serverStatus (connections, operations,
            # memory, network, latency) and per-database stats
            - --collector.diagnosticdata
            - --collector.dbstats
            - --web.listen-address=:${MONGODB_EXPORTER_PORT}
            - --log.level=info
          env:
            - name: MONGODB_USER
              valueFrom:
                secretKeyRef:
                  name: ${MONGODB_USERS_SECRET}
                  key: ${MONITOR_USER_KEY}
            - name: MONGODB_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: ${MONGODB_USERS_SECRET}
                  key: ${MONITOR_PASSWORD_KEY}
          ports:
            - name: metrics
              containerPort: ${MONGODB_EXPORTER_PORT}
              protocol: TCP
          readinessProbe:
            # dbplat-mongo-exporter-scale: port check only (/metrics is ~2 MB)
            tcpSocket:
              port: metrics
            initialDelaySeconds: 5
            periodSeconds: 10
            timeoutSeconds: 5
          livenessProbe:
            # dbplat-mongo-exporter-scale: port check only (/metrics is ~2 MB)
            tcpSocket:
              port: metrics
            initialDelaySeconds: 15
            periodSeconds: 20
            timeoutSeconds: 5
          resources:
            requests:
              cpu: 50m
              memory: 64Mi
            limits:
              cpu: 500m
              memory: 512Mi
---
apiVersion: v1
kind: Service
metadata:
  name: ${MONGODB_EXPORTER_NAME}
  namespace: ${MONGODB_NAMESPACE}
  labels:
    app.kubernetes.io/name: ${MONGODB_EXPORTER_NAME}
    app.kubernetes.io/component: mongodb-exporter
    newrelic.com/scrape: "true"
spec:
  selector:
    app.kubernetes.io/name: ${MONGODB_EXPORTER_NAME}
  ports:
    - name: metrics
      port: ${MONGODB_EXPORTER_PORT}
      targetPort: metrics
      protocol: TCP
EOF_MANIFEST

echo "[OK] MongoDB exporter resources converged"

###############################################################################
# STEP 7 — WAIT FOR EXPORTER
###############################################################################

echo
echo "[STEP 7] Wait for MongoDB exporter"

kubectl rollout status \
    deployment/"${MONGODB_EXPORTER_NAME}" \
    -n "${MONGODB_NAMESPACE}" \
    --timeout="${ROLLOUT_TIMEOUT}"

# dbplat-mongo-exporter-pod: pick the Ready pod that is not being removed (right after
# an update, the old pod can still be listed first).
EXPORTER_POD="$(
    kubectl get pods \
        -n "${MONGODB_NAMESPACE}" \
        -l "app.kubernetes.io/name=${MONGODB_EXPORTER_NAME}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.metadata.deletionTimestamp}{"|"}{.status.containerStatuses[0].ready}{"\n"}{end}' |
    awk -F'|' '$2 == "" && $3 == "true" { print $1; exit }'
)"

[[ -n "${EXPORTER_POD}" ]] || {
    echo "[ERROR] MongoDB exporter pod unavailable"
    exit 1
}

echo "[OK] MongoDB exporter ready: ${EXPORTER_POD}"

###############################################################################
# STEP 8 — VALIDATE EXPORTER METRICS
###############################################################################

echo
echo "[STEP 8] Validate MongoDB exporter metrics"

# Capture the large response to a file. Do not pipe a 2 MB shell variable into
# grep -q: with pipefail, grep's early exit can make printf fail with SIGPIPE.
EXPORTER_METRICS_FILE="$(mktemp)"
EXPORTER_METRICS_ERR="$(mktemp)"

for _dbplat_try in 1 2 3 4 5 6
do
    : > "${EXPORTER_METRICS_FILE}"
    : > "${EXPORTER_METRICS_ERR}"

    # dbplat-mongo-exporter-scale: port-forward (the API proxy cuts ~2 MB bodies)
    _pf_port=$((19200 + RANDOM % 700))
    kubectl port-forward -n "${MONGODB_NAMESPACE}" "pod/${EXPORTER_POD}" \
        "${_pf_port}:${MONGODB_EXPORTER_PORT}" >/dev/null 2>"${EXPORTER_METRICS_ERR}" &
    _pf_pid=$!
    for _w in 1 2 3 4 5 6 7 8 9 10; do
        curl -s -o /dev/null --max-time 1 "http://127.0.0.1:${_pf_port}/" 2>/dev/null && break
        sleep 0.5
    done
    _pf_rc=0
    curl -s --max-time 60 "http://127.0.0.1:${_pf_port}/metrics" \
        > "${EXPORTER_METRICS_FILE}" 2>>"${EXPORTER_METRICS_ERR}" || _pf_rc=$?
    kill "${_pf_pid}" 2>/dev/null || true
    wait "${_pf_pid}" 2>/dev/null || true
    if [[ "${_pf_rc}" -eq 0 ]]
    then
        if grep -Eq '^mongodb_up(\{[^}]*\})?[[:space:]]+1(\.0+)?$' "${EXPORTER_METRICS_FILE}" \
            && grep -q '^mongodb_ss_' "${EXPORTER_METRICS_FILE}"
        then
            break
        fi
    fi

    if [[ "${_dbplat_try}" -lt 6 ]]; then
        sleep 5
    fi
done

if ! grep -Eq '^mongodb_up(\{[^}]*\})?[[:space:]]+1(\.0+)?$' "${EXPORTER_METRICS_FILE}"
then
    if grep -Eq '^mongodb_up(\{|[[:space:]])' "${EXPORTER_METRICS_FILE}"
    then
        echo "[ERROR] MongoDB exporter cannot log in to MongoDB (mongodb_up 0)"
        kubectl logs -n "${MONGODB_NAMESPACE}" "${EXPORTER_POD}" --tail=20 || true
    else
        echo "[ERROR] MongoDB exporter returned no valid mongodb_up 1 metric"
        tail -5 "${EXPORTER_METRICS_FILE}" || true
        if [[ -s "${EXPORTER_METRICS_ERR}" ]]; then
            echo "[INFO] Kubernetes metrics request error:"
            tail -5 "${EXPORTER_METRICS_ERR}" || true
        fi
    fi
    rm -f "${EXPORTER_METRICS_FILE}" "${EXPORTER_METRICS_ERR}"
    exit 1
fi

echo "[OK] MongoDB exporter is connected to MongoDB (mongodb_up 1)"

if grep -q '^mongodb_ss_' "${EXPORTER_METRICS_FILE}"
then
    echo "[OK] Database activity metrics present (serverStatus). Key values now:"
    grep -E '^mongodb_ss_(connections|opcounters|mem_resident|network_bytes(In|Out))[{ ]' "${EXPORTER_METRICS_FILE}" |
        sed -n '1,14p' | sed 's/^/       /'
else
    echo "[ERROR] Exporter shows no database activity metrics (mongodb_ss_*)."
    echo "        The metrics response did not contain serverStatus activity metrics."
    echo "        Check exporter flags and logs:"
    kubectl logs -n "${MONGODB_NAMESPACE}" "${EXPORTER_POD}" --tail=20 || true
    rm -f "${EXPORTER_METRICS_FILE}" "${EXPORTER_METRICS_ERR}"
    exit 1
fi

rm -f "${EXPORTER_METRICS_FILE}" "${EXPORTER_METRICS_ERR}"

###############################################################################
# STEP 9 — ENABLE NRI-PROMETHEUS AND CONVERGE TARGET
###############################################################################

echo
echo "[STEP 9] Converge New Relic Prometheus MongoDB target"

VALUES_FILE="$(mktemp)"

cleanup() {
    rm -f "${VALUES_FILE}"
}

trap cleanup EXIT

cat > "${VALUES_FILE}" <<EOF_VALUES
nri-prometheus:
  enabled: true
  config:
    scrape_enabled_label: "newrelic.com/scrape"
    scrape_services: true
    scrape_endpoints: false
    scrape_duration: "30s"
    scrape_timeout: "25s"  # dbplat-mongo-exporter-scale
    # dbplat-mongo-nr-label-scrape: no fixed target. New Relic finds the
    # exporter Service by its newrelic.com/scrape label, so a MongoDB DESTROY
    # leaves no dead address behind (and nothing is scraped twice).
    targets: []
    transformations:
      - description: "MongoDB: keep only the metrics the dashboards use"
        ignore_metrics:
          - prefixes:
              - mongodb_
            except:
              - mongodb_up
              - mongodb_ss_connections
              - mongodb_ss_opcounters
              - mongodb_ss_opLatencies
              - mongodb_ss_mem_resident
              - mongodb_ss_mem_virtual
              - mongodb_ss_network_bytesIn
              - mongodb_ss_network_bytesOut
              - mongodb_ss_network_numRequests
              - mongodb_ss_asserts
              - mongodb_ss_uptime
              - mongodb_ss_globalLock_currentQueue
              - mongodb_ss_globalLock_activeClients
              - mongodb_ss_metrics_document
              - mongodb_ss_metrics_cursor_open
              - mongodb_ss_wt_cache_bytes_currently_in_the_cache
              - mongodb_ss_wt_cache_maximum_bytes_configured
              - mongodb_members_
              - mongodb_dbstats_
EOF_VALUES

helm upgrade \
    --install \
    "${NEWRELIC_RELEASE}" \
    newrelic/nri-bundle \
    --namespace "${NEWRELIC_NAMESPACE}" \
    --reuse-values \
    -f "${VALUES_FILE}" \
    --wait \
    --timeout=1800s

echo "[OK] New Relic Prometheus MongoDB target converged"
SCRAPE_SINCE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"  # dbplat-mongo-nr-label-scrape

###############################################################################
# STEP 10 — VALIDATE NRI-PROMETHEUS
###############################################################################

echo
echo "[STEP 10] Validate nri-prometheus"

NRI_PROM_POD="$(
    kubectl get pods \
        -n "${NEWRELIC_NAMESPACE}" \
        -l app.kubernetes.io/name=nri-prometheus \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

if [[ -z "${NRI_PROM_POD}" ]]
then
    echo "[ERROR] nri-prometheus pod was not created"
    kubectl get pods -n "${NEWRELIC_NAMESPACE}"
    exit 1
fi

kubectl wait \
    --for=condition=Ready \
    pod/"${NRI_PROM_POD}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --timeout="${ROLLOUT_TIMEOUT}"

echo "[OK] nri-prometheus ready: ${NRI_PROM_POD}"

###############################################################################
# STEP 11 — VALIDATE SCRAPE ACTIVITY
###############################################################################

echo
echo "[STEP 11] Validate New Relic can scrape MongoDB"

# dbplat-mongo-nr-label-scrape: prove it, do not just print old log lines.
# (a) fetch the exporter from inside the cluster, the way New Relic does
SCRAPE_URL="http://${MONGODB_EXPORTER_NAME}.${MONGODB_NAMESPACE}.svc.cluster.local:${MONGODB_EXPORTER_PORT}/metrics"
# dbplat-k8s-run-once: start the check pod, wait for it to finish, then read its log --
# "kubectl run -i --rm" returned nothing on AKS (pod finished before kubectl attached, or
# was not allowed to start). Up to 3 tries: the exporter's service is seconds old.
source "${ROOT_DIR}/platform/lib/k8s_run_once.sh"
CHECK_POD="dbplat-scrape-check-$$"
SCRAPE_OK=false
for attempt in 1 2 3; do
    SCRAPE_OUT="$(k8s_run_once "${NEWRELIC_NAMESPACE}" "${CHECK_POD}" busybox:1.36 120 -- wget -qO- -T 10 "${SCRAPE_URL}" 2>&1 || true)"
    if grep -Eq '^mongodb_up(\{[^}]*\})? 1$' <<< "${SCRAPE_OUT}"; then SCRAPE_OK=true; break; fi
    echo "[INFO] Scrape check ${attempt}/3: no mongodb_up 1 yet -- $(printf '%s\n' "${SCRAPE_OUT}" | grep -v '^#' | tail -1 | cut -c1-160)"
    [[ "${attempt}" -lt 3 ]] && sleep 10
done
if [[ "${SCRAPE_OK}" == true ]]; then
    echo "[OK] Exporter reachable inside the cluster: ${SCRAPE_URL} (mongodb_up 1)"
else
    echo "[ERROR] Exporter NOT reachable inside the cluster: ${SCRAPE_URL}"
    printf '%s\n' "${SCRAPE_OUT:-(no output and no reason -- see: kubectl get events -n ${NEWRELIC_NAMESPACE})}" | grep -v '^#' | tail -5 | sed 's/^/        /'
    exit 1
fi

# (b) one full scrape cycle, then only New Relic's log lines from THIS run
echo "[INFO] Waiting one scrape cycle (35 s)..."
sleep 35
NRI_PROM_POD="$(
    kubectl get pods -n "${NEWRELIC_NAMESPACE}" -l app.kubernetes.io/name=nri-prometheus \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true
)"
SCRAPE_ERRORS="$(
    kubectl logs -n "${NEWRELIC_NAMESPACE}" "${NRI_PROM_POD}" --since-time="${SCRAPE_SINCE}" 2>/dev/null |
    grep -i "${MONGODB_EXPORTER_NAME}" | grep -iE 'level=(warning|error)' || true
)"
if [[ -n "${SCRAPE_ERRORS}" ]]; then
    echo "[ERROR] New Relic reported scrape errors for MongoDB since ${SCRAPE_SINCE}:"
    printf '%s\n' "${SCRAPE_ERRORS}" | tail -3 | cut -c1-240 | sed 's/^/        /'
    exit 1
fi
echo "[OK] New Relic scraped MongoDB with no errors since ${SCRAPE_SINCE}"
echo "[INFO] Check in New Relic: FROM Metric SELECT latest(mongodb_up) SINCE 10 minutes ago"

# dbplat-mongo-nr-status: record completion for the app (atomic write)
cat > "${NR_STATE_FILE}.tmp" <<EOF_STATE
{
  "status": "REGISTERED",
  "marker": "${MONGODB_CLUSTER}",
  "verified_at": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
}
EOF_STATE
mv "${NR_STATE_FILE}.tmp" "${NR_STATE_FILE}"
echo "[OK] New Relic MongoDB registration state recorded"

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " MONGODB REGISTERED INTO NEW RELIC"
echo "=================================================="

echo
echo "MongoDB cluster : ${MONGODB_CLUSTER}"
echo "Replica set     : ${REPLICA_SET}"
echo "Exporter        : ${MONGODB_EXPORTER_NAME}"
echo "Metrics port    : ${MONGODB_EXPORTER_PORT}"
echo "Monitor user    : clusterMonitor"
echo
