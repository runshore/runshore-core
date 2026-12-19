#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

###############################################################################
# Environment
###############################################################################

source "${ROOT_DIR}/shared/env/platform.env"

MYSQL_NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"

PXC_NAME="${PXC_NAME:-pxc-db}"

NEWRELIC_CONFIGMAP="${NEWRELIC_CONFIGMAP:-newrelic-bundle-nrk8s-integrations-cfg}"
NEWRELIC_DAEMONSET="${NEWRELIC_DAEMONSET:-newrelic-bundle-nrk8s-kubelet}"

MYSQL_MONITOR_USER="${MYSQL_MONITOR_USER:-newrelic_monitor}"
MYSQL_MONITOR_DATABASE="${MYSQL_MONITOR_DATABASE:-mysql}"
MYSQL_MONITOR_SECRET="${MYSQL_MONITOR_SECRET:-newrelic-mysql-secret}"

STATE_DIR="${ROOT_DIR}/runtime/state/newrelic-registration"
STATE_FILE="${STATE_DIR}/mysql-kubernetes.json"

MYSQL_PORT="${MYSQL_PORT:-3306}"

###############################################################################
# Helpers
###############################################################################

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

decode_secret() {
    local namespace="$1"
    local secret="$2"
    local key="$3"

    kubectl get secret "${secret}" \
        -n "${namespace}" \
        -o "jsonpath={.data.${key}}" |
    base64 --decode
}

###############################################################################
# Registration state
###############################################################################

mkdir -p "${STATE_DIR}"
rm -f "${STATE_FILE}"

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " REGISTER MYSQL (PXC) INTO NEW RELIC"
echo "=================================================="

###############################################################################
# STEP 1 — Validate prerequisites
###############################################################################

echo
echo "[STEP 1] Validate prerequisites"

command -v kubectl >/dev/null 2>&1 ||
    fail "kubectl unavailable"

command -v openssl >/dev/null 2>&1 ||
    fail "openssl unavailable"

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null ||
    fail "Kubernetes API unavailable"

kubectl get namespace "${MYSQL_NAMESPACE}" >/dev/null ||
    fail "MySQL namespace unavailable: ${MYSQL_NAMESPACE}"

kubectl get namespace "${NEWRELIC_NAMESPACE}" >/dev/null ||
    fail "New Relic namespace unavailable: ${NEWRELIC_NAMESPACE}"

kubectl get pxc "${PXC_NAME}" \
    -n "${MYSQL_NAMESPACE}" \
    >/dev/null ||
    fail "PXC cluster unavailable: ${MYSQL_NAMESPACE}/${PXC_NAME}"

kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null ||
    fail "New Relic integrations ConfigMap unavailable"

kubectl get daemonset "${NEWRELIC_DAEMONSET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null ||
    fail "New Relic kubelet DaemonSet unavailable"

echo "[OK] Kubernetes, PXC and New Relic available"

###############################################################################
# STEP 2 — Validate PXC health
###############################################################################

echo
echo "[STEP 2] Validate PXC cluster health"

PXC_STATUS="$(
    kubectl get pxc "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.status.state}' \
        2>/dev/null || true
)"

if [[ "${PXC_STATUS}" != "ready" ]]; then
    fail "PXC cluster is not ready (state=${PXC_STATUS:-unknown})"
fi

PXC_READY="$(
    kubectl get pods \
        -n "${MYSQL_NAMESPACE}" \
        -l "app.kubernetes.io/component=pxc" \
        --no-headers 2>/dev/null |
    awk '$2 == "1/1" && $3 == "Running" {count++} END {print count+0}'
)"

[[ "${PXC_READY}" -gt 0 ]] ||
    fail "No healthy PXC pods discovered"

echo "[OK] PXC cluster ready"
echo "[INFO] Healthy PXC pods : ${PXC_READY}"

###############################################################################
# STEP 3 — Discover PXC endpoint
###############################################################################

echo
echo "[STEP 3] Discover PXC HAProxy endpoint"

MYSQL_SERVICE="${PXC_NAME}-haproxy"

kubectl get service "${MYSQL_SERVICE}" \
    -n "${MYSQL_NAMESPACE}" \
    >/dev/null ||
    fail "PXC HAProxy service unavailable: ${MYSQL_SERVICE}"

MYSQL_HOST="${MYSQL_SERVICE}.${MYSQL_NAMESPACE}.svc.cluster.local"

echo "[OK] MySQL endpoint discovered"
echo "[INFO] Host : ${MYSQL_HOST}"
echo "[INFO] Port : ${MYSQL_PORT}"

###############################################################################
# STEP 4 — Discover administrative credential
###############################################################################

echo
echo "[STEP 4] Discover PXC administrative credential"

PXC_SECRET="$(
    kubectl get pxc "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.spec.secretsName}' \
        2>/dev/null || true
)"

if [[ -z "${PXC_SECRET}" ]]; then
    PXC_SECRET="${PXC_NAME}-secrets"
fi

kubectl get secret "${PXC_SECRET}" \
    -n "${MYSQL_NAMESPACE}" \
    >/dev/null ||
    fail "PXC credential secret unavailable: ${PXC_SECRET}"

ROOT_PASSWORD="$(
    decode_secret \
        "${MYSQL_NAMESPACE}" \
        "${PXC_SECRET}" \
        root
)"

[[ -n "${ROOT_PASSWORD}" ]] ||
    fail "PXC root password is empty"

echo "[OK] PXC administrative credential available"

###############################################################################
# STEP 5 — Discover writable PXC pod
###############################################################################

echo
echo "[STEP 5] Discover PXC pod"

PXC_POD="$(
    kubectl get pods \
        -n "${MYSQL_NAMESPACE}" \
        -l "app.kubernetes.io/component=pxc" \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

[[ -n "${PXC_POD}" ]] ||
    fail "Unable to discover running PXC pod"

echo "[OK] Using PXC pod: ${PXC_POD}"

###############################################################################
# STEP 6 — Generate/reuse monitoring credential
###############################################################################

echo
echo "[STEP 6] Converge New Relic MySQL monitoring credential"

if kubectl get secret "${MYSQL_MONITOR_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    MYSQL_MONITOR_PASSWORD="$(
        decode_secret \
            "${NEWRELIC_NAMESPACE}" \
            "${MYSQL_MONITOR_SECRET}" \
            password
    )"

    echo "[INFO] Existing monitoring credential reused"
else
    MYSQL_MONITOR_PASSWORD="$(
        openssl rand -base64 32 |
        tr -d '\n'
    )"

    [[ -n "${MYSQL_MONITOR_PASSWORD}" ]] ||
        fail "Unable to generate monitoring password"

    echo "[INFO] New monitoring credential generated"
fi

###############################################################################
# STEP 7 — Converge MySQL monitoring account
###############################################################################

echo
echo "[STEP 7] Converge MySQL monitoring account"

# Passwords are passed to mysql through environment variables rather than
# embedded into SQL command-line arguments. SQL receives the monitoring
# password through a quoted heredoc expansion performed here.
kubectl exec \
    -i \
    -n "${MYSQL_NAMESPACE}" \
    "${PXC_POD}" \
    -- env MYSQL_PWD="${ROOT_PASSWORD}" \
    mysql \
        -uroot \
        --protocol=socket <<SQL
CREATE USER IF NOT EXISTS
    '${MYSQL_MONITOR_USER}'@'%'
    IDENTIFIED BY '${MYSQL_MONITOR_PASSWORD}';

ALTER USER
    '${MYSQL_MONITOR_USER}'@'%'
    IDENTIFIED BY '${MYSQL_MONITOR_PASSWORD}';

GRANT PROCESS, REPLICATION CLIENT
    ON *.*
    TO '${MYSQL_MONITOR_USER}'@'%';

GRANT SELECT
    ON *.*
    TO '${MYSQL_MONITOR_USER}'@'%';

GRANT SELECT
    ON performance_schema.*
    TO '${MYSQL_MONITOR_USER}'@'%';

FLUSH PRIVILEGES;
SQL

echo "[OK] MySQL monitoring account converged"

###############################################################################
# STEP 8 — Validate monitoring login
###############################################################################

echo
echo "[STEP 8] Validate monitoring account connectivity"

LOGIN_RESULT="$(
    kubectl exec \
        -n "${MYSQL_NAMESPACE}" \
        "${PXC_POD}" \
        -- env MYSQL_PWD="${MYSQL_MONITOR_PASSWORD}" \
        mysql \
            -u"${MYSQL_MONITOR_USER}" \
            -h"${MYSQL_HOST}" \
            -P"${MYSQL_PORT}" \
            --protocol=tcp \
            -Nse 'SELECT 1;' \
        2>/dev/null || true
)"

if [[ "${LOGIN_RESULT}" != "1" ]]; then
    fail "New Relic monitoring account cannot connect through HAProxy"
fi

echo "[OK] Monitoring account can connect through PXC HAProxy"

###############################################################################
# STEP 9 — Converge New Relic telemetry secret
###############################################################################

echo
echo "[STEP 9] Converge New Relic MySQL telemetry secret"

kubectl create secret generic "${MYSQL_MONITOR_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --from-literal=username="${MYSQL_MONITOR_USER}" \
    --from-literal=password="${MYSQL_MONITOR_PASSWORD}" \
    --from-literal=database="${MYSQL_MONITOR_DATABASE}" \
    --from-literal=host="${MYSQL_HOST}" \
    --from-literal=port="${MYSQL_PORT}" \
    --dry-run=client \
    -o yaml |
kubectl apply -f -

echo "[OK] ${MYSQL_MONITOR_SECRET} ready"

###############################################################################
# STEP 10 — Configure New Relic MySQL integration
###############################################################################

echo
echo "[STEP 10] Configure New Relic MySQL integration"

MYSQL_CONFIG="$(
cat <<EOF_CONFIG
integrations:
  - name: nri-mysql
    env:
      HOSTNAME: ${MYSQL_HOST}
      PORT: ${MYSQL_PORT}
      USERNAME: ${MYSQL_MONITOR_USER}
      PASSWORD: ${MYSQL_MONITOR_PASSWORD}
      DATABASE: ${MYSQL_MONITOR_DATABASE}
      ENABLE_SSL: false
      REMOTE_MONITORING: true
      # dbplat-mysql-extended (14 Nov): InnoDB buffer pool read requests / disk reads (cache hit %)
      # and the other extended counters are sent only with these two flags.
      EXTENDED_METRICS: true
      EXTENDED_INNODB_METRICS: true
    interval: 15s
EOF_CONFIG
)"

PATCH="$(
    MYSQL_CONFIG="${MYSQL_CONFIG}" python3 - <<'PY'
import json
import os

print(json.dumps({
    "data": {
        "mysql-config.yml": os.environ["MYSQL_CONFIG"]
    }
}))
PY
)"

kubectl patch configmap "${NEWRELIC_CONFIGMAP}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --type=merge \
    -p "${PATCH}"

echo "[OK] mysql-config.yml installed"

###############################################################################
# STEP 11 — Restart New Relic agents
###############################################################################

echo
echo "[STEP 11] Restart New Relic agents"

kubectl rollout restart \
    daemonset/"${NEWRELIC_DAEMONSET}" \
    -n "${NEWRELIC_NAMESPACE}"

kubectl rollout status \
    daemonset/"${NEWRELIC_DAEMONSET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --timeout=180s

echo "[OK] New Relic agents refreshed"

###############################################################################
# STEP 12 — Validate registration artifacts
###############################################################################

echo
echo "[STEP 12] Validate registration"

LIVE_CONFIG="$(
    kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
        -n "${NEWRELIC_NAMESPACE}" \
        -o jsonpath='{.data.mysql-config\.yml}' \
        2>/dev/null || true
)"

[[ -n "${LIVE_CONFIG}" ]] ||
    fail "mysql-config.yml absent after registration"

grep -q 'name: nri-mysql' <<< "${LIVE_CONFIG}" ||
    fail "nri-mysql absent from integration configuration"

grep -q "HOSTNAME: ${MYSQL_HOST}" <<< "${LIVE_CONFIG}" ||
    fail "PXC HAProxy endpoint absent from integration configuration"

kubectl get secret "${MYSQL_MONITOR_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null ||
    fail "${MYSQL_MONITOR_SECRET} absent after registration"

echo "[OK] nri-mysql configuration present"
echo "[OK] PXC HAProxy endpoint present"
echo "[OK] MySQL telemetry secret present"

# Registration status becomes TRUE only after the complete workflow above
# has succeeded. The UI reads this marker rather than intermediate resources.
TMP_STATE="${STATE_FILE}.tmp"
cat > "${TMP_STATE}" <<EOF_STATE
{
  "status": "REGISTERED",
  "marker": "${PXC_NAME}",
  "verified_at": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
}
EOF_STATE
mv "${TMP_STATE}" "${STATE_FILE}"

echo "[OK] New Relic MySQL registration state recorded"

###############################################################################
# Complete
###############################################################################

echo
echo "=================================================="
echo " MYSQL REGISTERED INTO NEW RELIC"
echo "=================================================="
echo
