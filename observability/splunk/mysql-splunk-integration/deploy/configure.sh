#!/usr/bin/env bash
set -Eeuo pipefail

###############################################################################
# MYSQL / PXC -> SPLUNK HEC
#
# Architecture:
#
#   PXC
#     -> Percona native LogCollector / Fluent Bit
#     -> Splunk HEC
#
# MySQL currently uses:
#
#   log_error=stderr
#
# Therefore this integration does NOT attempt to read:
#
#   /var/lib/mysql/mysqld-error.log
#
# The Percona Operator owns the PXC StatefulSet and LogCollector lifecycle.
#
# Safety:
#   - idempotent
#   - no PVC deletion
#   - no cluster-wide Pod deletion
#   - controlled single-Pod recycling only when required
#   - never prints the HEC token
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

MYSQL_NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"

PXC_NAME="${MYSQL_PXC_NAME:-pxc-db}"

SPLUNK_SERVICE="${SPLUNK_SERVICE:-splunk-s1-standalone-service}"
SPLUNK_RUNTIME_SECRET="${SPLUNK_RUNTIME_SECRET:-splunk-splunk-secret}"

MYSQL_HEC_SECRET="${MYSQL_SPLUNK_SECRET:-mysql-splunk-hec}"
MYSQL_HEC_KEY="${MYSQL_HEC_KEY:-SPLUNK_HEC_TOKEN}"

FLUENTBIT_IMAGE="${MYSQL_FLUENTBIT_IMAGE:-percona/fluentbit:4.0.1-1}"

SPLUNK_INDEX="${SPLUNK_INDEX:-main}"
SPLUNK_SOURCE="${SPLUNK_SOURCE:-mysql}"
SPLUNK_SOURCETYPE="${SPLUNK_SOURCETYPE:-mysql:pxc}"

RECONCILE_TIMEOUT="${MYSQL_SPLUNK_RECONCILE_TIMEOUT:-900}"

STATE_DIR="${ROOT_DIR}/shared/state/mysql-splunk"
BACKUP_FILE="${STATE_DIR}/${PXC_NAME}-before-splunk.yaml"

log() {
    printf '%s\n' "$*"
}

die() {
    printf '[ERROR] %s\n' "$*" >&2
    exit 1
}

require_commands() {
    command -v kubectl >/dev/null 2>&1 ||
        die "kubectl is required"

    command -v jq >/dev/null 2>&1 ||
        die "jq is required"

    command -v base64 >/dev/null 2>&1 ||
        die "base64 is required"

    command -v shasum >/dev/null 2>&1 ||
        die "shasum is required"

    command -v mktemp >/dev/null 2>&1 ||
        die "mktemp is required"
}

require_resources() {
    kubectl get namespace "${MYSQL_NAMESPACE}" >/dev/null ||
        die "MySQL namespace not found: ${MYSQL_NAMESPACE}"

    kubectl get namespace "${SPLUNK_NAMESPACE}" >/dev/null ||
        die "Splunk namespace not found: ${SPLUNK_NAMESPACE}"

    kubectl get pxc "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" >/dev/null ||
        die "PXC not found: ${MYSQL_NAMESPACE}/${PXC_NAME}"

    kubectl get svc "${SPLUNK_SERVICE}" \
        -n "${SPLUNK_NAMESPACE}" >/dev/null ||
        die "Splunk HEC service not found: ${SPLUNK_NAMESPACE}/${SPLUNK_SERVICE}"

    kubectl get secret "${SPLUNK_RUNTIME_SECRET}" \
        -n "${SPLUNK_NAMESPACE}" >/dev/null ||
        die "Splunk runtime Secret not found: ${SPLUNK_NAMESPACE}/${SPLUNK_RUNTIME_SECRET}"

    local token_length

    token_length="$(
        kubectl get secret "${SPLUNK_RUNTIME_SECRET}" \
            -n "${SPLUNK_NAMESPACE}" \
            -o json |
        jq -r '.data.hec_token // empty' |
        base64 --decode |
        wc -c |
        tr -d ' '
    )"

    [[ "${token_length}" -gt 0 ]] ||
        die "Splunk runtime Secret contains no usable hec_token"
}

prerequisites() {
    log
    log "[STEP 1] Validate prerequisites"

    require_commands
    require_resources

    log "[OK] PXC: ${PXC_NAME}"
    log "[OK] Splunk HEC service: ${SPLUNK_SERVICE}"
    log "[OK] Splunk runtime Secret: ${SPLUNK_RUNTIME_SECRET}"
    log "[INFO] HEC token value was never displayed"
}

discover() {
    log
    log "[STEP 2] Discover current PXC LogCollector state"

    log "[INFO] Current logcollector configuration:"
    kubectl get pxc "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.spec.logcollector}' |
        jq . 2>/dev/null || true

    log
    log "[INFO] Current logCollectorSecretName:"
    kubectl get pxc "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.spec.logCollectorSecretName}{"\n"}'

    log
    log "[INFO] Current PXC Pods:"
    kubectl get pods \
        -n "${MYSQL_NAMESPACE}" \
        -l app.kubernetes.io/component=pxc \
        -o wide
}

converge_secret() {
    log
    log "[STEP 3] Converge MySQL-local Splunk HEC Secret"

    local token

    token="$(
        kubectl get secret "${SPLUNK_RUNTIME_SECRET}" \
            -n "${SPLUNK_NAMESPACE}" \
            -o jsonpath='{.data.hec_token}' |
        base64 --decode
    )"

    [[ -n "${token}" ]] ||
        die "Splunk HEC token is empty"

    kubectl create secret generic "${MYSQL_HEC_SECRET}" \
        -n "${MYSQL_NAMESPACE}" \
        --from-literal="${MYSQL_HEC_KEY}=${token}" \
        --dry-run=client \
        -o yaml |
        kubectl apply -f -

    unset token

    log "[OK] ${MYSQL_NAMESPACE}/${MYSQL_HEC_SECRET} converged"
    log "[INFO] HEC token value was never displayed"
}

validate_mysql_secret() {
    kubectl get secret "${MYSQL_HEC_SECRET}" \
        -n "${MYSQL_NAMESPACE}" >/dev/null ||
        die "MySQL HEC Secret not found: ${MYSQL_NAMESPACE}/${MYSQL_HEC_SECRET}"

    local token_length

    token_length="$(
        kubectl get secret "${MYSQL_HEC_SECRET}" \
            -n "${MYSQL_NAMESPACE}" \
            -o jsonpath="{.data.${MYSQL_HEC_KEY}}" |
        base64 --decode |
        wc -c |
        tr -d ' '
    )"

    [[ "${token_length}" -gt 0 ]] ||
        die "MySQL HEC Secret contains an empty ${MYSQL_HEC_KEY}"

    log "[OK] MySQL HEC Secret exists and contains a token"
    log "[INFO] HEC token value was never displayed"
}

configure() {
    log
    log "[STEP 4] Configure Percona native LogCollector -> Splunk HEC"

    mkdir -p "${STATE_DIR}"

    kubectl get pxc "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        -o yaml > "${BACKUP_FILE}"

    log "[OK] PXC configuration backup:"
    log "     ${BACKUP_FILE}"

    local patch_file
    patch_file="$(mktemp "${STATE_DIR}/pxc-splunk-patch.XXXXXX.yaml")"

    cat > "${patch_file}" <<'PATCH_EOF'
spec:
  logCollectorSecretName: mysql-splunk-hec
  logcollector:
    enabled: true
    image: percona/fluentbit:4.0.1-1
    configuration: |
      [OUTPUT]
          Name              splunk
          Match             *
          Host              splunk-s1-standalone-service.splunk.svc.cluster.local
          Port              8088
          tls               on
          tls.verify        off
          splunk_token      ${SPLUNK_HEC_TOKEN}
          event_index       main
          event_source      mysql
          event_sourcetype  mysql:pxc
          retry_limit       no_limits
PATCH_EOF

    kubectl patch pxc "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        --type=merge \
        --patch-file "${patch_file}"

    rm -f "${patch_file}"

    log "[OK] Percona LogCollector desired state converged"
}

ready_pxc_count() {
    kubectl get pods \
        -n "${MYSQL_NAMESPACE}" \
        -l app.kubernetes.io/component=pxc \
        -o json |
    jq '
        [
            .items[]?
            | select(
                any(
                    .status.containerStatuses[]?;
                    .name == "pxc" and .ready == true
                )
              )
        ]
        | length
    '
}

wait_for_pxc_ready() {
    local expected="$1"
    local start
    start="$(date +%s)"

    while true; do
        local ready
        ready="$(ready_pxc_count)"

        log "[INFO] PXC readiness: ${ready}/${expected}"

        if [[ "${ready}" -eq "${expected}" ]]; then
            return 0
        fi

        local elapsed
        elapsed=$(( $(date +%s) - start ))

        if (( elapsed >= RECONCILE_TIMEOUT )); then
            kubectl get pods \
                -n "${MYSQL_NAMESPACE}" \
                -l app.kubernetes.io/component=pxc \
                -o wide || true

            die "PXC readiness timed out"
        fi

        sleep 10
    done
}

validate_logs_container() {
    local pod="$1"

    kubectl get pod "${pod}" \
        -n "${MYSQL_NAMESPACE}" >/dev/null ||
        return 1

    local containers
    containers="$(
        kubectl get pod "${pod}" \
            -n "${MYSQL_NAMESPACE}" \
            -o jsonpath='{range .spec.containers[*]}{.name}{"\n"}{end}'
    )"

    printf '%s\n' "${containers}" | grep -qx 'logs' || return 1
    printf '%s\n' "${containers}" | grep -qx 'logrotate' || return 1

    return 0
}

reconcile() {
    log
    log "[STEP 5] Reconcile Percona LogCollector"

    local expected
    expected="$(
        kubectl get pxc "${PXC_NAME}" \
            -n "${MYSQL_NAMESPACE}" \
            -o jsonpath='{.spec.pxc.size}'
    )"

    [[ "${expected}" =~ ^[0-9]+$ ]] ||
        die "Invalid PXC replica count: ${expected}"

    wait_for_pxc_ready "${expected}"

    local start
    start="$(date +%s)"

    while true; do
        local missing=0
        local pod

        while IFS= read -r pod; do
            [[ -n "${pod}" ]] || continue

            if ! validate_logs_container "${pod}"; then
                log "[INFO] ${pod}: waiting for Percona logs/logrotate containers"
                missing=1
            else
                log "[OK] ${pod}: logs + logrotate containers present"
            fi
        done < <(
            kubectl get pods \
                -n "${MYSQL_NAMESPACE}" \
                -l app.kubernetes.io/component=pxc \
                -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
        )

        local ready
        ready="$(ready_pxc_count)"

        local elapsed
        elapsed=$(( $(date +%s) - start ))

        if [[ "${missing}" -eq 0 && "${ready}" -eq "${expected}" ]]; then
            log "[OK] Percona LogCollector fully reconciled"
            return 0
        fi

        log "[INFO] Waiting for Operator reconciliation (${elapsed}s)"

        if (( elapsed >= RECONCILE_TIMEOUT )); then
            kubectl get pods \
                -n "${MYSQL_NAMESPACE}" \
                -o wide || true

            die "Percona LogCollector reconciliation timed out"
        fi

        sleep 10
    done
}

validate() {
    log
    log "[STEP 6] Validate MySQL -> Percona Fluent Bit -> Splunk"

    local enabled
    enabled="$(
        kubectl get pxc "${PXC_NAME}" \
            -n "${MYSQL_NAMESPACE}" \
            -o jsonpath='{.spec.logcollector.enabled}'
    )"

    [[ "${enabled}" == "true" ]] ||
        die "PXC LogCollector is not enabled"

    local secret_name
    secret_name="$(
        kubectl get pxc "${PXC_NAME}" \
            -n "${MYSQL_NAMESPACE}" \
            -o jsonpath='{.spec.logCollectorSecretName}'
    )"

    [[ "${secret_name}" == "${MYSQL_HEC_SECRET}" ]] ||
        die "PXC LogCollector Secret is ${secret_name:-<empty>}, expected ${MYSQL_HEC_SECRET}"

    local configuration
    configuration="$(
        kubectl get pxc "${PXC_NAME}" \
            -n "${MYSQL_NAMESPACE}" \
            -o jsonpath='{.spec.logcollector.configuration}'
    )"

    grep -q 'Name[[:space:]]*splunk' <<< "${configuration}" ||
        die "Splunk output is not configured"

    grep -q 'retry_limit[[:space:]]*no_limits' <<< "${configuration}" ||
        die "Fluent Bit retry policy is not configured"

    kubectl get secret "${MYSQL_HEC_SECRET}" \
        -n "${MYSQL_NAMESPACE}" >/dev/null ||
        die "MySQL HEC Secret is missing"

    local pod="${PXC_NAME}-pxc-0"

    validate_logs_container "${pod}" ||
        die "${pod}: Percona logs/logrotate containers are missing"

    kubectl exec \
        -n "${MYSQL_NAMESPACE}" \
        "${pod}" \
        -c logs -- \
        /opt/fluent-bit/bin/fluent-bit -o splunk -h \
        >/dev/null 2>&1 ||
        die "Percona Fluent Bit Splunk output plugin is unavailable"

    log "[OK] LogCollector enabled"
    log "[OK] LogCollector Secret: ${secret_name}"
    log "[OK] Splunk output configured"
    log "[OK] Percona Fluent Bit Splunk output plugin available"
    log "[OK] Percona logs container present"
    log "[OK] Percona logrotate container present"

    log
    log "[INFO] Live HEC delivery is handled by the native Fluent Bit pipeline."
    log "[INFO] MySQL performance metrics remain separate from this log pipeline."
}

reset() {
    log
    log "============================================================"
    log " RESET MYSQL -> SPLUNK INTEGRATION"
    log "============================================================"

    kubectl patch pxc "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        --type=merge \
        -p '{
          "spec": {
            "logCollectorSecretName": null,
            "logcollector": {
              "enabled": false,
              "configuration": null
            }
          }
        }'

    kubectl delete secret "${MYSQL_HEC_SECRET}" \
        -n "${MYSQL_NAMESPACE}" \
        --ignore-not-found=true

    log "[OK] Percona LogCollector configuration disabled"
    log "[OK] MySQL-local Splunk HEC Secret removed"
    log "[INFO] Splunk server and platform-owned credential were left untouched"
}

all() {
    log
    log "============================================================"
    log " MYSQL -> SPLUNK INTEGRATION"
    log "============================================================"

    prerequisites
    discover
    converge_secret
    validate_mysql_secret
    configure
    reconcile
    validate

    log
    log "============================================================"
    log " STATUS: MYSQL -> SPLUNK CONFIGURED"
    log "============================================================"
}

usage() {
    cat <<'USAGE_EOF'
Usage:
  configure.sh <function>

Functions:
  prerequisites  Validate prerequisites
  discover       Show current PXC LogCollector state
  secret         Converge MySQL-local HEC Secret
  configure      Configure Percona Fluent Bit -> Splunk
  reconcile      Wait for Operator reconciliation
  validate       Validate resulting integration
  reset          Disable integration and remove local Secret
  all            Run complete lifecycle
USAGE_EOF
}

case "${1:-}" in
    prerequisites)
        prerequisites
        ;;
    discover)
        discover
        ;;
    secret)
        require_commands
        require_resources
        converge_secret
        ;;
    configure)
        require_commands
        require_resources
        validate_mysql_secret
        configure
        ;;
    reconcile)
        require_commands
        require_resources
        reconcile
        ;;
    validate)
        require_commands
        require_resources
        validate
        ;;
    reset)
        require_commands
        require_resources
        reset
        ;;
    all)
        all
        ;;
    -h|--help|"")
        usage
        ;;
    *)
        die "Unknown function: ${1}"
        ;;
esac
