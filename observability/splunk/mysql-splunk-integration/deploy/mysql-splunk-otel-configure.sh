#!/usr/bin/env bash
set -Eeuo pipefail

###############################################################################
# MYSQL / PXC -> SPLUNK VIA SPLUNK OPENTELEMETRY COLLECTOR
#
# PURPOSE
#   Replace the MySQL/PXC-specific Percona Fluent Bit -> Splunk path with a
#   Splunk OpenTelemetry Collector sidecar.
#
# ARCHITECTURE
#
#   PXC Pod
#     ├── pxc
#     ├── otel-mysql-splunk
#     │      └── filelog -> Splunk HEC exporter
#     └── existing MySQL data volume
#             └── /var/lib/mysql/mysqld-error.log
#
#   Splunk Server / HEC / token / index remain unchanged.
#
# WHY A SIDECAR
#
#   The PXC error log lives inside the PXC Pod's database volume. A normal
#   Kubernetes OTel DaemonSet is designed for node-level/container log
#   collection and does not automatically see this private database volume.
#
#   Percona documents custom PXC sidecars and sidecar volume mounts for
#   monitoring integrations.
#
#   Splunk documents the Splunk Distribution of OpenTelemetry Collector as
#   its recommended Kubernetes collection architecture and the Splunk HEC
#   exporter for logs and metrics.
#
# IMPORTANT
#
#   This script deliberately changes only MySQL/PXC.
#   It does not redeploy Splunk.
#   It does not modify PostgreSQL/MongoDB/SAP ASE integrations.
#
# IDEMPOTENCY
#
#   all()
#     prerequisites -> discover -> secret -> configure -> reconcile -> validate
#
#   Re-running the script converges the same desired state.
#
# SAFETY
#
#   - Never manually deletes PXC Pods.
#   - Percona Operator performs the rolling reconciliation.
#   - Refuses to overwrite unrelated custom PXC sidecars.
#   - Backs up the PXC CR before changing observability ownership.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

MYSQL_NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
PXC_NAME="${MYSQL_PXC_NAME:-pxc-db}"

SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"
SPLUNK_SERVICE="${SPLUNK_SERVICE:-splunk-s1-standalone-service}"

MYSQL_HEC_SECRET="${MYSQL_SPLUNK_SECRET:-mysql-splunk-hec}"
MYSQL_HEC_KEY="${MYSQL_HEC_KEY:-SPLUNK_HEC_TOKEN}"

OTEL_SIDECAR_NAME="${MYSQL_OTEL_SIDECAR_NAME:-otel-mysql-splunk}"
OTEL_CONFIGMAP="${MYSQL_OTEL_CONFIGMAP:-mysql-splunk-otel-config}"

# Pin this in the repository or override it in the environment.
# Do not use :latest in production.
OTEL_IMAGE="${MYSQL_OTEL_IMAGE:-quay.io/signalfx/splunk-otel-collector:0.157.0}"

SPLUNK_INDEX="${SPLUNK_INDEX:-main}"
SPLUNK_SOURCE="${SPLUNK_SOURCE:-mysql}"
SPLUNK_SOURCETYPE="${SPLUNK_SOURCETYPE:-mysql:pxc}"

RECONCILE_TIMEOUT="${MYSQL_OTEL_RECONCILE_TIMEOUT:-900}"

STATE_DIR="${ROOT_DIR}/shared/state/mysql-splunk-otel"

log() {
    printf '%s\n' "$*"
}

die() {
    printf '[ERROR] %s\n' "$*" >&2
    exit 1
}

k() {
    kubectl "$@"
}

require_commands() {
    command -v kubectl >/dev/null 2>&1 || die "kubectl is required"
    command -v jq >/dev/null 2>&1 || die "jq is required"
    command -v base64 >/dev/null 2>&1 || die "base64 is required"
    command -v sha256sum >/dev/null 2>&1 || {
        command -v shasum >/dev/null 2>&1 || die "sha256sum or shasum is required"
    }
}

secret_sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum
    else
        shasum -a 256
    fi
}

###############################################################################
# PXC / SPLUNK DISCOVERY
###############################################################################

require_pxc() {
    k get pxc "${PXC_NAME}" -n "${MYSQL_NAMESPACE}" >/dev/null ||
        die "PXC ${MYSQL_NAMESPACE}/${PXC_NAME} not found"
}

validate_splunk() {
    k get svc "${SPLUNK_SERVICE}" -n "${SPLUNK_NAMESPACE}" >/dev/null ||
        die "Splunk HEC service ${SPLUNK_NAMESPACE}/${SPLUNK_SERVICE} not found"

    k get secret "${MYSQL_HEC_SECRET}" -n "${MYSQL_NAMESPACE}" >/dev/null ||
        die "MySQL HEC Secret ${MYSQL_NAMESPACE}/${MYSQL_HEC_SECRET} not found"

    local token
    token="$(
        k get secret "${MYSQL_HEC_SECRET}" -n "${MYSQL_NAMESPACE}" \
            -o jsonpath="{.data.${MYSQL_HEC_KEY}}" |
        base64 --decode
    )"

    [[ -n "${token}" ]] || die "HEC token is empty in ${MYSQL_NAMESPACE}/${MYSQL_HEC_SECRET}"

    unset token

    log "[OK] Splunk HEC service: ${SPLUNK_SERVICE}"
    log "[OK] MySQL HEC Secret: ${MYSQL_HEC_SECRET}"
    log "[INFO] HEC token value was never displayed"
}

###############################################################################
# PXC DATABASE VOLUME
#
# The existing PXC Pod already has the database volume mounted at
# /var/lib/mysql. We use the same volume name in the sidecar so OTel can read
# the same log file. The script checks the live Pod before it changes the CR.
###############################################################################

discover_mysql_volume() {
    local pod="${PXC_NAME}-pxc-0"

    local volume_name
    volume_name="$(
        k get pod "${pod}" -n "${MYSQL_NAMESPACE}" -o json |
        jq -r '
          [
            .spec.containers[]
            | select(.name == "pxc")
            | .volumeMounts[]?
            | select(.mountPath == "/var/lib/mysql")
            | .name
          ][0] // empty
        '
    )"

    [[ -n "${volume_name}" ]] ||
        die "Could not identify the live PXC volume mounted at /var/lib/mysql"

    PXC_DATA_VOLUME="${volume_name}"

    log "[OK] PXC database volume: ${PXC_DATA_VOLUME} -> /var/lib/mysql"
}

###############################################################################
# SAFETY: EXISTING CUSTOM SIDECARS
###############################################################################

validate_sidecar_ownership() {
    local sidecars

    sidecars="$(
        k get pxc "${PXC_NAME}" -n "${MYSQL_NAMESPACE}" -o json |
        jq -c '.spec.pxc.sidecars // []'
    )"

    if jq -e --arg n "${OTEL_SIDECAR_NAME}" '
        any(.[]?; .name != $n)
    ' <<<"${sidecars}" >/dev/null; then
        die "PXC contains unrelated custom sidecars; refusing to replace them automatically"
    fi

    log "[OK] No unrelated custom PXC sidecars detected"
}

###############################################################################
# MYSQL UID/GID
#
# Read the current database identity so the OTel sidecar can read the MySQL
# log without running as root.
###############################################################################

discover_mysql_identity() {
    local pod="${PXC_NAME}-pxc-0"

    MYSQL_UID="$(
        k exec -n "${MYSQL_NAMESPACE}" "${pod}" -c pxc -- id -u mysql
    )"
    MYSQL_GID="$(
        k exec -n "${MYSQL_NAMESPACE}" "${pod}" -c pxc -- id -g mysql
    )"

    [[ "${MYSQL_UID}" =~ ^[0-9]+$ ]] || die "Invalid MySQL UID: ${MYSQL_UID}"
    [[ "${MYSQL_GID}" =~ ^[0-9]+$ ]] || die "Invalid MySQL GID: ${MYSQL_GID}"

    log "[OK] MySQL UID/GID: ${MYSQL_UID}/${MYSQL_GID}"
}

###############################################################################
# OTel CONFIGURATION
#
# Splunk's current documentation supports:
#   filelog receiver -> logs pipeline -> splunk_hec exporter
#
# The collector reads the live MySQL error log and sends it to the existing
# Splunk Enterprise HEC endpoint.
###############################################################################

write_otel_config() {
    mkdir -p "${STATE_DIR}"

    local config="${STATE_DIR}/mysql-pxc-otel.yaml"

    cat >"${config}" <<EOF
extensions:
  health_check:
    endpoint: 0.0.0.0:13133

  file_storage:
    directory: /var/lib/otel/file-storage

receivers:
  filelog/mysql:
    include:
      - /var/lib/mysql/mysqld-error.log
    start_at: end
    storage: file_storage
    include_file_path: true
    include_file_name: false

processors:
  memory_limiter:
    check_interval: 1s
    limit_mib: 128
    spike_limit_mib: 32

  batch:
    send_batch_size: 64
    timeout: 1s

  resource/mysql:
    attributes:
      - key: com.splunk.source
        value: ${SPLUNK_SOURCE}
        action: upsert
      - key: com.splunk.sourcetype
        value: ${SPLUNK_SOURCETYPE}
        action: upsert
      - key: com.splunk.index
        value: ${SPLUNK_INDEX}
        action: upsert

exporters:
  splunk_hec/mysql:
    endpoint: https://${SPLUNK_SERVICE}.${SPLUNK_NAMESPACE}.svc.cluster.local:8088/services/collector
    token: "\${SPLUNK_HEC_TOKEN}"
    source: ${SPLUNK_SOURCE}
    sourcetype: ${SPLUNK_SOURCETYPE}
    index: ${SPLUNK_INDEX}
    timeout: 10s
    tls:
      insecure_skip_verify: true

    retry_on_failure:
      enabled: true
      initial_interval: 5s
      max_interval: 30s
      max_elapsed_time: 0s

    sending_queue:
      enabled: true
      num_consumers: 2
      queue_size: 1000

service:
  extensions:
    - health_check
    - file_storage

  pipelines:
    logs/mysql:
      receivers:
        - filelog/mysql
      processors:
        - memory_limiter
        - resource/mysql
        - batch
      exporters:
        - splunk_hec/mysql
EOF

    OTEL_CONFIG_FILE="${config}"

    log "[OK] OTel configuration rendered:"
    log "     ${config}"
}

###############################################################################
# CONFIGMAP CONVERGENCE
###############################################################################

converge_configmap() {
    k create configmap "${OTEL_CONFIGMAP}" \
        -n "${MYSQL_NAMESPACE}" \
        --from-file=collector.yaml="${OTEL_CONFIG_FILE}" \
        --dry-run=client \
        -o yaml |
    k apply -f -

    log "[OK] OTel ConfigMap converged: ${OTEL_CONFIGMAP}"
}

###############################################################################
# PATCH DESIRED PXC STATE
#
# Percona supports:
#   spec.pxc.sidecars
#   spec.pxc.sidecarVolumes
#
# The custom sidecar mounts the existing PXC MySQL volume read-only plus the
# OTel ConfigMap and private OTel storage.
#
# Percona's documented sidecar model supports volumeMounts and sidecarVolumes.
###############################################################################

converge_pxc() {
    local patch_file
    patch_file="$(mktemp "${STATE_DIR}/pxc-otel-patch.XXXXXX.json")"
    trap 'rm -f "${patch_file}"' RETURN

    jq -n \
        --arg sidecar_name "${OTEL_SIDECAR_NAME}" \
        --arg image "${OTEL_IMAGE}" \
        --arg configmap "${OTEL_CONFIGMAP}" \
        --arg data_volume "${PXC_DATA_VOLUME}" \
        --arg uid "${MYSQL_UID}" \
        --arg gid "${MYSQL_GID}" '
        {
          spec: {
            logCollectorSecretName: null,

            logcollector: {
              enabled: false,
              configuration: null
            },

            pxc: {
              sidecars: [
                {
                  name: $sidecar_name,
                  image: $image,
                  imagePullPolicy: IfNotPresent,

                  command: ["/otelcol"],
                  args: [
                    "--config=/etc/otel/collector/collector.yaml"
                  ],

                  env: [
                    {
                      name: "SPLUNK_HEC_TOKEN",
                      valueFrom: {
                        secretKeyRef: {
                          name: "mysql-splunk-hec",
                          key: "SPLUNK_HEC_TOKEN"
                        }
                      }
                    }
                  ],

                  securityContext: {
                    runAsUser: ($uid | tonumber),
                    runAsGroup: ($gid | tonumber),
                    runAsNonRoot: true,
                    allowPrivilegeEscalation: false
                  },

                  resources: {
                    requests: {
                      cpu: "50m",
                      memory: "128Mi"
                    },
                    limits: {
                      cpu: "250m",
                      memory: "256Mi"
                    }
                  },

                  volumeMounts: [
                    {
                      name: $data_volume,
                      mountPath: "/var/lib/mysql",
                      readOnly: true
                    },
                    {
                      name: "mysql-splunk-otel-config",
                      mountPath: "/etc/otel/collector",
                      readOnly: true
                    },
                    {
                      name: "mysql-splunk-otel-data",
                      mountPath: "/var/lib/otel"
                    }
                  ]
                }
              ],

              sidecarVolumes: [
                {
                  name: "mysql-splunk-otel-config",
                  configMap: {
                    name: $configmap
                  }
                },
                {
                  name: "mysql-splunk-otel-data",
                  emptyDir: {}
                }
              ]
            }
          }
        }
    ' >"${patch_file}"

    k patch pxc "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        --type=merge \
        --patch-file "${patch_file}"

    log "[OK] PXC OTel desired state converged"
}

###############################################################################
# RECONCILIATION
#
# The Operator owns the PXC StatefulSet rollout.
###############################################################################

wait_for_rollout() {
    local start
    start="$(date +%s)"

    while true; do
        local elapsed=$(( $(date +%s) - start ))
        local total=0
        local ready=0

        while IFS= read -r pod; do
            [[ -n "${pod}" ]] || continue

            total=$((total + 1))

            local states
            states="$(
                k get pod "${pod}" -n "${MYSQL_NAMESPACE}" -o json |
                jq -r --arg n "${OTEL_SIDECAR_NAME}" '
                  [
                    .status.containerStatuses[]?
                    | select((.name == "pxc" or .name == $n) and .ready == true)
                  ] | length
                '
            )"

            if [[ "${states}" == "2" ]]; then
                ready=$((ready + 1))
            fi
        done < <(
            k get pods -n "${MYSQL_NAMESPACE}" \
                -l app.kubernetes.io/component=pxc \
                -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
        )

        log "[INFO] PXC OTel reconciliation: ${ready}/${total} ready (${elapsed}s)"

        if [[ "${total}" -eq 3 && "${ready}" -eq 3 ]]; then
            log "[OK] PXC OTel sidecars fully reconciled"
            return 0
        fi

        if (( elapsed >= RECONCILE_TIMEOUT )); then
            k get pods -n "${MYSQL_NAMESPACE}" \
                -l app.kubernetes.io/component=pxc \
                -o wide || true
            die "Timed out waiting for PXC OTel reconciliation"
        fi

        sleep 10
    done
}

###############################################################################
# VALIDATION
###############################################################################

validate_runtime() {
    local failures=0
    local exec_attempts=6
    local exec_delay=5

    while IFS= read -r pod; do
        [[ -n "${pod}" ]] || continue

        local names
        names="$(
            k get pod "${pod}" -n "${MYSQL_NAMESPACE}" \
                -o jsonpath='{range .spec.containers[*]}{.name}{"\n"}{end}'
        )"

        if printf '%s\n' "${names}" | grep -qx 'logs'; then
            log "[ERROR] ${pod}: Percona Fluent Bit logs container still present"
            failures=1
        fi

        if printf '%s\n' "${names}" | grep -qx 'logrotate'; then
            log "[ERROR] ${pod}: Percona Fluent Bit logrotate container still present"
            failures=1
        fi

        if ! printf '%s\n' "${names}" | grep -qx "${OTEL_SIDECAR_NAME}"; then
            log "[ERROR] ${pod}: OTel sidecar missing"
            failures=1
            continue
        fi

        local binary_ok=false
        local attempt

        for ((attempt=1; attempt<=exec_attempts; attempt++)); do
            if k exec -n "${MYSQL_NAMESPACE}" "${pod}" \
                -c "${OTEL_SIDECAR_NAME}" -- \
                /otelcol --version >/dev/null 2>&1; then
                binary_ok=true
                break
            fi

            if (( attempt < exec_attempts )); then
                log "[INFO] ${pod}: OTel binary check temporarily unavailable; retry ${attempt}/${exec_attempts}"
                sleep "${exec_delay}"
            fi
        done

        if [[ "${binary_ok}" != "true" ]]; then
            log "[ERROR] ${pod}: OTel binary check failed after ${exec_attempts} attempts"
            failures=1
        fi

        local log_ok=false

        for ((attempt=1; attempt<=exec_attempts; attempt++)); do
            if k exec -n "${MYSQL_NAMESPACE}" "${pod}" \
                -c "${OTEL_SIDECAR_NAME}" -- \
                sh -c 'test -r /var/lib/mysql/mysqld-error.log' >/dev/null 2>&1; then
                log_ok=true
                break
            fi

            if (( attempt < exec_attempts )); then
                log "[INFO] ${pod}: MySQL log readability check temporarily unavailable; retry ${attempt}/${exec_attempts}"
                sleep "${exec_delay}"
            fi
        done

        if [[ "${log_ok}" != "true" ]]; then
            log "[ERROR] ${pod}: OTel cannot read /var/lib/mysql/mysqld-error.log after ${exec_attempts} attempts"
            failures=1
        fi

        if [[ "${binary_ok}" == "true" && "${log_ok}" == "true" ]]; then
            log "[OK] ${pod}: OTel sidecar present and MySQL log readable"
        fi
    done < <(
        k get pods -n "${MYSQL_NAMESPACE}" \
            -l app.kubernetes.io/component=pxc \
            -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
    )

    if (( failures != 0 )); then
        return 1
    fi
}
validate_pxc_health() {
    local password
    password="$(
        k get secret internal-pxc-db -n "${MYSQL_NAMESPACE}" \
            -o jsonpath='{.data.root}' |
        base64 --decode
    )"

    while IFS= read -r pod; do
        [[ -n "${pod}" ]] || continue

        k exec -n "${MYSQL_NAMESPACE}" "${pod}" -c pxc -- \
            mysql -uroot -p"${password}" -NBe \
            "SELECT @@hostname, @@wsrep_local_state_comment, @@wsrep_cluster_status, @@wsrep_ready;"
    done < <(
        k get pods -n "${MYSQL_NAMESPACE}" \
            -l app.kubernetes.io/component=pxc \
            -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
    )

    unset password
}

validate() {
    log
    log "[STEP 6] Validate MySQL -> OTel -> Splunk"

    validate_runtime
    validate_pxc_health

    log
    log "[OK] MySQL/PXC OTel runtime validated"
    log "[INFO] Verify real indexed events in Splunk with:"
    log "       index=${SPLUNK_INDEX} source=${SPLUNK_SOURCE} sourcetype=\"${SPLUNK_SOURCETYPE}\" earliest=-15m"
}

###############################################################################
# RESET
###############################################################################

reset() {
    log
    log "[STEP] Reset MySQL OTel integration"

    local sidecars
    sidecars="$(
        k get pxc "${PXC_NAME}" -n "${MYSQL_NAMESPACE}" -o json |
        jq -c '.spec.pxc.sidecars // []'
    )"

    if jq -e --arg n "${OTEL_SIDECAR_NAME}" '
        any(.[]?; .name == $n)
    ' <<<"${sidecars}" >/dev/null; then

        k patch pxc "${PXC_NAME}" \
            -n "${MYSQL_NAMESPACE}" \
            --type=merge \
            -p '{
              "spec": {
                "pxc": {
                  "sidecars": null,
                  "sidecarVolumes": null
                }
              }
            }'
    fi

    k delete configmap "${OTEL_CONFIGMAP}" \
        -n "${MYSQL_NAMESPACE}" \
        --ignore-not-found=true

    log "[OK] MySQL OTel sidecar configuration removed"
    log "[INFO] This reset does not redeploy Splunk."
}

###############################################################################
# ALL
###############################################################################

all() {
    log
    log "============================================================"
    log " MYSQL -> SPLUNK OTEL INTEGRATION"
    log "============================================================"

    log "[STEP 1] Preconditions"
    require_commands
    require_pxc
    validate_splunk
    discover_mysql_volume
    validate_sidecar_ownership
    discover_mysql_identity
    log "[OK] Preconditions passed"

    log
    log "[STEP 2] Discover"
    k get pxc "${PXC_NAME}" -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='crVersion={.spec.crVersion}{"\n"}'
    k get pods -n "${MYSQL_NAMESPACE}" \
        -l app.kubernetes.io/component=pxc -o wide

    log
    log "[STEP 3] Prepare OTel configuration"
    mkdir -p "${STATE_DIR}"
    k get pxc "${PXC_NAME}" -n "${MYSQL_NAMESPACE}" -o yaml \
        >"${STATE_DIR}/${PXC_NAME}-before-otel.yaml"
    write_otel_config
    converge_configmap

    log
    log "[STEP 4] Switch MySQL log transport to OTel"
    converge_pxc

    log
    log "[STEP 5] Reconcile PXC"
    wait_for_rollout

    validate

    log
    log "============================================================"
    log " STATUS: MYSQL -> SPLUNK OTEL CONFIGURED"
    log "============================================================"
}

usage() {
    cat <<USAGE
Usage:
  $0 <function>

Functions:
  prerequisites  Validate prerequisites
  discover       Show current PXC observability state
  configure      Render/converge OTel configuration
  reconcile      Wait for Operator rollout
  validate       Validate OTel runtime and PXC health
  reset          Remove MySQL OTel sidecar configuration
  all            Complete idempotent migration to OTel
USAGE
}

case "${1:-}" in
    prerequisites) require_commands; require_pxc; validate_splunk; discover_mysql_volume; validate_sidecar_ownership; discover_mysql_identity ;;
    discover) k get pxc "${PXC_NAME}" -n "${MYSQL_NAMESPACE}" -o yaml ;;
    configure) discover_mysql_volume; discover_mysql_identity; mkdir -p "${STATE_DIR}"; write_otel_config; converge_configmap; converge_pxc ;;
    reconcile) wait_for_rollout ;;
    validate) validate ;;
    reset) reset ;;
    all) all ;;
    -h|--help|"") usage ;;
    *) die "Unknown function: ${1}" ;;
esac
