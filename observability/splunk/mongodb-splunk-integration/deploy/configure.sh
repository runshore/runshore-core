#!/usr/bin/env bash
# dbplat-count-no-crd: a missing operator (no CRD) counts as 0 instead of a silent exit under pipefail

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

if [[ -f "${ROOT_DIR}/shared/env/platform.env" ]]
then
    source "${ROOT_DIR}/shared/env/platform.env"
fi

if [[ -f "${ROOT_DIR}/shared/env/splunk.env" ]]
then
    source "${ROOT_DIR}/shared/env/splunk.env"
fi

###############################################################################
# CONFIGURATION
###############################################################################

MONGODB_NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"

SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"
SPLUNK_SERVICE="${SPLUNK_SERVICE:-splunk-s1-standalone-service}"

INTEGRATION_SECRET="${INTEGRATION_SECRET:-mongodb-splunk-hec}"

ROLLout_TIMEOUT="${SPLUNK_ROLLOUT_TIMEOUT:-300s}"
ROLLOUT_TIMEOUT="${SPLUNK_ROLLOUT_TIMEOUT:-300s}"

BACKUP_ROOT="${ROOT_DIR}/runtime/backups/splunk/mongodb"
mkdir -p "${BACKUP_ROOT}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_DIR="${BACKUP_ROOT}/${TIMESTAMP}"
mkdir -p "${BACKUP_DIR}"

###############################################################################
# LOGGING
###############################################################################

echo
echo "=================================================="
echo " MONGODB -> SPLUNK REGISTRATION"
echo "=================================================="

###############################################################################
# HELPERS
###############################################################################

normalize_configuration() {
    printf '%s\n' "$1" |
        tr -d '\r' |
        sed \
            -e 's/[[:space:]]*$//' \
            -e '/^[[:space:]]*$/d'
}

desired_configuration() {
    cat <<EOF_CONFIGURATION
[OUTPUT]
    Name              splunk
    Match             *
    Host              ${SPLUNK_SERVICE}.${SPLUNK_NAMESPACE}.svc.cluster.local
    Port              8088
    tls               on
    tls.verify        off
    splunk_token      \${SPLUNK_HEC_TOKEN}
    event_index       main
    event_source      mongodb
    event_sourcetype  mongodb:mongod
    retry_limit       no_limits
EOF_CONFIGURATION
}

###############################################################################
# STEP 1 — VALIDATE PREREQUISITES
###############################################################################

echo
echo "[STEP 1] Validate prerequisites"

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

kubectl cluster-info >/dev/null 2>&1 || {
    echo "[ERROR] Kubernetes API unavailable"
    exit 1
}

PSMDB_COUNT="$(
    { kubectl get psmdb -A \
        --no-headers 2>/dev/null || true; } |
    wc -l |
    tr -d ' '
)"

if [[ "${PSMDB_COUNT}" -ne 1 ]]
then
    echo "[ERROR] Expected exactly one PerconaServerMongoDB cluster"
    echo "[ERROR] Found: ${PSMDB_COUNT}"
    kubectl get psmdb -A || true
    exit 1
fi

MONGODB_CLUSTER="$(
    kubectl get psmdb -A \
        -o jsonpath='{.items[0].metadata.name}'
)"

MONGODB_NAMESPACE="$(
    kubectl get psmdb -A \
        -o jsonpath='{.items[0].metadata.namespace}'
)"

[[ -n "${MONGODB_CLUSTER}" ]] || {
    echo "[ERROR] MongoDB cluster could not be discovered"
    exit 1
}

[[ -n "${MONGODB_NAMESPACE}" ]] || {
    echo "[ERROR] MongoDB namespace could not be discovered"
    exit 1
}

kubectl get svc "${SPLUNK_SERVICE}" \
    -n "${SPLUNK_NAMESPACE}" \
    >/dev/null 2>&1 || {
        echo "[ERROR] Splunk HEC service unavailable:"
        echo "        ${SPLUNK_NAMESPACE}/${SPLUNK_SERVICE}"
        exit 1
    }

echo "[OK] PSMDB: ${MONGODB_CLUSTER}"
echo "[OK] Splunk HEC service: ${SPLUNK_SERVICE}"

###############################################################################
# STEP 2 — DISCOVER CURRENT LOGCOLLECTOR
###############################################################################

echo
echo "[STEP 2] Discover PSMDB logcollector"

CURRENT_CONFIGURATION="$(
    kubectl get psmdb "${MONGODB_CLUSTER}" \
        -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.spec.logcollector.configuration}' \
        2>/dev/null || true
)"

CURRENT_ENABLED="$(
    kubectl get psmdb "${MONGODB_CLUSTER}" \
        -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.spec.logcollector.enabled}' \
        2>/dev/null || true
)"

CURRENT_ENVFROM="$(
    kubectl get psmdb "${MONGODB_CLUSTER}" \
        -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.spec.logcollector.envFrom}' \
        2>/dev/null || true
)"

if [[ -n "${CURRENT_CONFIGURATION}" ]]
then
    echo "[INFO] Existing PSMDB logcollector configuration detected"
else
    echo "[INFO] PSMDB logcollector configuration is absent"
fi

###############################################################################
# STEP 3 — BUILD DESIRED CONFIGURATION
###############################################################################

echo
echo "[STEP 3] Build desired Splunk configuration"

DESIRED_CONFIGURATION="$(desired_configuration)"

CURRENT_NORMALIZED="$(normalize_configuration "${CURRENT_CONFIGURATION}")"
DESIRED_NORMALIZED="$(normalize_configuration "${DESIRED_CONFIGURATION}")"

if [[ -n "${CURRENT_NORMALIZED}" ]]
then
    if [[ "${CURRENT_NORMALIZED}" == "${DESIRED_NORMALIZED}" ]]
    then
        echo "[OK] Existing logcollector configuration already matches desired state"
        CONFIGURATION_MATCH=true
    else
        echo "[ERROR] Existing custom logcollector configuration detected"
        echo "[ERROR] Refusing to overwrite non-equivalent configuration"
        echo
        echo "Current configuration:"
        printf '%s\n' "${CURRENT_CONFIGURATION}"
        echo
        echo "Desired configuration:"
        printf '%s\n' "${DESIRED_CONFIGURATION}"
        exit 1
    fi
else
    CONFIGURATION_MATCH=false
    echo "[INFO] Desired logcollector configuration is not currently present"
fi

###############################################################################
# STEP 4 — BACK UP CURRENT PSMDB
###############################################################################

echo
echo "[STEP 4] Back up current PSMDB definition"

kubectl get psmdb "${MONGODB_CLUSTER}" \
    -n "${MONGODB_NAMESPACE}" \
    -o yaml \
    > "${BACKUP_DIR}/psmdb-before-splunk.yaml"

echo "[OK] Backup written:"
echo "     ${BACKUP_DIR}/psmdb-before-splunk.yaml"

###############################################################################
# STEP 5 — CONVERGE SPLUNK HEC SECRET
###############################################################################

echo
echo "[STEP 5] Converge Splunk HEC credential secret"

SPLUNK_HEC_SECRET="${SPLUNK_HEC_SECRET:-splunk-s1-standalone-secret-v1}"

kubectl get secret "${SPLUNK_HEC_SECRET}" \
    -n "${SPLUNK_NAMESPACE}" \
    >/dev/null 2>&1 || {
        echo "[ERROR] Splunk HEC secret unavailable:"
        echo "        ${SPLUNK_NAMESPACE}/${SPLUNK_HEC_SECRET}"
        exit 1
    }

HEC_TOKEN="$(
    kubectl get secret "${SPLUNK_HEC_SECRET}" \
        -n "${SPLUNK_NAMESPACE}" \
        -o jsonpath='{.data.hec_token}' |
    base64 -d
)"

[[ -n "${HEC_TOKEN}" ]] || {
    echo "[ERROR] Splunk HEC token unavailable"
    exit 1
}

kubectl create secret generic "${INTEGRATION_SECRET}" \
    -n "${MONGODB_NAMESPACE}" \
    --from-literal=SPLUNK_HEC_TOKEN="${HEC_TOKEN}" \
    --dry-run=client \
    -o yaml |
kubectl apply -f -

echo "[OK] MongoDB Splunk HEC secret converged"

###############################################################################
# STEP 6 — VERIFY FLUENT BIT IMAGE
###############################################################################

echo
echo "[STEP 6] Verify PSMDB Fluent Bit image"

FLUENTBIT_IMAGE="$(
    kubectl get psmdb "${MONGODB_CLUSTER}" \
        -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.spec.logcollector.image}' \
        2>/dev/null || true
)"

if [[ -z "${FLUENTBIT_IMAGE}" ]]
then
    echo "[ERROR] PSMDB Fluent Bit image unavailable"
    exit 1
fi

echo "[OK] Fluent Bit image: ${FLUENTBIT_IMAGE}"

###############################################################################
# STEP 7 — CONVERGE PSMDB LOGCOLLECTOR
###############################################################################

echo
echo "[STEP 7] Converge MongoDB -> Splunk logcollector"

if [[ "${CONFIGURATION_MATCH}" == "true" ]] &&
   [[ "${CURRENT_ENABLED}" == "true" ]] &&
   [[ -n "${CURRENT_ENVFROM}" ]]
then
    echo "[OK] PSMDB logcollector already converged"
else
    kubectl patch psmdb "${MONGODB_CLUSTER}" \
        -n "${MONGODB_NAMESPACE}" \
        --type=merge \
        -p "$(
            python3 - \
                "${DESIRED_CONFIGURATION}" \
                "${INTEGRATION_SECRET}" <<'PY'
import json
import sys

configuration = sys.argv[1]
secret_name = sys.argv[2]

print(json.dumps({
    "spec": {
        "logcollector": {
            "enabled": True,
            "envFrom": [
                {
                    "secretRef": {
                        "name": secret_name
                    }
                }
            ],
            "configuration": configuration
        }
    }
}))
PY
        )"

    echo "[OK] PSMDB logcollector configuration converged"
fi

###############################################################################
# STEP 8 — WAIT FOR MONGODB LOGCOLLECTOR
###############################################################################

echo
echo "[STEP 8] Wait for MongoDB logcollector reconciliation"

for _ in {1..60}
do
    READY_COUNT="$(
        kubectl get pods \
            -n "${MONGODB_NAMESPACE}" \
            -l "app.kubernetes.io/component=mongod" \
            --field-selector=status.phase=Running \
            -o jsonpath='{range .items[*]}{.status.containerStatuses[?(@.name=="mongod")].ready}{"\n"}{end}' \
            2>/dev/null |
        grep -c '^true$' || true
    )"

    if [[ "${READY_COUNT}" -ge 3 ]]
    then
        break
    fi

    sleep 5
done

READY_COUNT="$(
    kubectl get pods \
        -n "${MONGODB_NAMESPACE}" \
        -l "app.kubernetes.io/component=mongod" \
        --field-selector=status.phase=Running \
        -o jsonpath='{range .items[*]}{.status.containerStatuses[?(@.name=="mongod")].ready}{"\n"}{end}' \
        2>/dev/null |
    grep -c '^true$' || true
)"

if [[ "${READY_COUNT}" -lt 3 ]]
then
    echo "[ERROR] MongoDB replica set did not reach 3 ready mongod containers"
    kubectl get pods -n "${MONGODB_NAMESPACE}"
    exit 1
fi

echo "[OK] MongoDB replica set healthy: ${READY_COUNT} mongod containers ready"

###############################################################################
# STEP 9 — VALIDATE LOGCOLLECTOR
###############################################################################

echo
echo "[STEP 9] Validate MongoDB Splunk logcollector"

FINAL_CONFIGURATION="$(
    kubectl get psmdb "${MONGODB_CLUSTER}" \
        -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.spec.logcollector.configuration}' \
        2>/dev/null || true
)"

FINAL_NORMALIZED="$(normalize_configuration "${FINAL_CONFIGURATION}")"

[[ "${FINAL_NORMALIZED}" == "${DESIRED_NORMALIZED}" ]] || {
    echo "[ERROR] MongoDB logcollector configuration does not match desired state"
    exit 1
}

FINAL_ENABLED="$(
    kubectl get psmdb "${MONGODB_CLUSTER}" \
        -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.spec.logcollector.enabled}' \
        2>/dev/null || true
)"

[[ "${FINAL_ENABLED}" == "true" ]] || {
    echo "[ERROR] MongoDB logcollector is not enabled"
    exit 1
}

kubectl get secret "${INTEGRATION_SECRET}" \
    -n "${MONGODB_NAMESPACE}" \
    >/dev/null 2>&1 || {
        echo "[ERROR] MongoDB Splunk HEC secret is absent"
        exit 1
    }

echo "[OK] MongoDB logcollector configuration validated"
echo "[OK] MongoDB Splunk HEC secret validated"

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " MONGODB -> SPLUNK REGISTRATION READY"
echo "=================================================="

echo
echo "MongoDB cluster : ${MONGODB_CLUSTER}"
echo "MongoDB namespace: ${MONGODB_NAMESPACE}"
echo "Splunk service  : ${SPLUNK_SERVICE}"
echo "Event index     : main"
echo "Event source    : mongodb"
echo "Event sourcetype: mongodb:mongod"
echo
