#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../platform/lib/helm_compat.sh"

set -Eeuo pipefail

###############################################################################
# PERCONA XTRADB CLUSTER OPERATOR 1.19.1 -> 1.20.0
#
# Helm chart and Operator image versions are tracked independently:
#
#   CURRENT HELM CHART     : pxc-operator-1.17.0
#   CURRENT OPERATOR IMAGE : percona/percona-xtradb-cluster-operator:1.19.1
#
# TARGET:
#
#   TARGET HELM CHART      : pxc-operator-1.20.0
#   TARGET OPERATOR IMAGE  : percona/percona-xtradb-cluster-operator:1.20.0
#   TARGET CR              : 1.20.0
#
# PXC COMPONENT TARGETS:
#
#   PXC        8.0.45-36.1
#   XtraBackup 8.0.35-35.1
#   HAProxy    2.8.18-1
#   Fluent Bit 5.0.6-1
#
# The script is safe to re-run. It accepts either the original state or the
# intermediate state already reached during the previous Helm attempt.
#
# PXC health is based on the actual MySQL/WSREP state:
#
#   pxc container Ready
#   MySQL accepts 127.0.0.1:3306
#   wsrep_local_state_comment = Synced
#   wsrep_cluster_status      = Primary
#   wsrep_ready               = ON
#
# PXC Pods are NOT manually deleted by this script.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

###############################################################################
# INSTALLATION SETTINGS
###############################################################################

KUBE_CONTEXT="${KUBE_CONTEXT:-lima-k8s-admin@lima-k8s}"
NAMESPACE="${MYSQL_NAMESPACE:-mysql}"

HELM_RELEASE="${PXC_OPERATOR_HELM_RELEASE:-pxc-operator}"
HELM_REPOSITORY="${PXC_OPERATOR_HELM_REPOSITORY:-percona}"
HELM_CHART="${PXC_OPERATOR_HELM_CHART:-pxc-operator}"

PXC_NAME="${MYSQL_PXC_NAME:-pxc-db}"

PXC_ROOT_SECRET="${MYSQL_PXC_ROOT_SECRET:-internal-pxc-db}"
PXC_ROOT_SECRET_KEY="${MYSQL_PXC_ROOT_SECRET_KEY:-root}"

###############################################################################
# VERSION SETTINGS
###############################################################################

CURRENT_HELM_CHART_VERSION="${CURRENT_HELM_CHART_VERSION:-1.17.0}"
TARGET_HELM_CHART_VERSION="${TARGET_HELM_CHART_VERSION:-1.20.0}"

CURRENT_OPERATOR_VERSION="${CURRENT_OPERATOR_VERSION:-1.19.1}"
TARGET_OPERATOR_VERSION="${TARGET_OPERATOR_VERSION:-1.20.0}"

###############################################################################
# TARGET IMAGES
###############################################################################

TARGET_OPERATOR_IMAGE="percona/percona-xtradb-cluster-operator:1.20.0"
TARGET_INITCONTAINER_IMAGE="percona/percona-xtradb-cluster-operator:1.20.0"
TARGET_PXC_IMAGE="percona/percona-xtradb-cluster:8.0.45-36.1"
TARGET_BACKUP_IMAGE="percona/percona-xtrabackup:8.0.35-35.1"
TARGET_HAPROXY_IMAGE="percona/haproxy:2.8.18-1"
TARGET_FLUENTBIT_IMAGE="percona/fluentbit:5.0.6-1"

###############################################################################
# UPDATE POLICY
###############################################################################

TARGET_UPDATE_STRATEGY="SmartUpdate"
TARGET_UPGRADE_APPLY="Never"

###############################################################################
# STATE BACKUP
###############################################################################

BACKUP_DIR="${ROOT_DIR}/shared/state/mysql-pxc-upgrade-1.20"

###############################################################################
# PERCONA MANIFESTS
###############################################################################

CRD_URL="https://raw.githubusercontent.com/percona/percona-xtradb-cluster-operator/v1.20.0/deploy/crd.yaml"
RBAC_URL="https://raw.githubusercontent.com/percona/percona-xtradb-cluster-operator/v1.20.0/deploy/rbac.yaml"

###############################################################################
# KUBECTL WRAPPER
###############################################################################

kubectl_scoped() {
    kubectl --context "${KUBE_CONTEXT}" "$@"
}

###############################################################################
# REQUIREMENTS
###############################################################################

require_command() {
    command -v "$1" >/dev/null 2>&1 || {
        echo "[ERROR] Required command not found: $1"
        exit 1
    }
}

require_commands() {
    require_command kubectl
    require_command helm
    require_command jq
    require_command base64
}

###############################################################################
# OPERATOR DISCOVERY
###############################################################################

get_operator_deployment() {
    kubectl_scoped get deployment \
        -n "${NAMESPACE}" \
        -l "app.kubernetes.io/instance=${HELM_RELEASE}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' |
        head -n 1
}

get_operator_image() {
    local deployment="$1"

    kubectl_scoped get deployment "${deployment}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{range .spec.template.spec.containers[*]}{.name}{" => "}{.image}{"\n"}{end}' |
        awk -F' => ' '/percona-xtradb-cluster-operator/ {print $2; exit}'
}

get_helm_chart() {
    helm list \
        -n "${NAMESPACE}" \
        -f "^${HELM_RELEASE}$" \
        -o json |
        jq -r '.[0].chart'
}

###############################################################################
# PXC DETAILS
###############################################################################

get_pxc_size() {
    kubectl_scoped get pxc "${PXC_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.spec.pxc.size}'
}

get_pxc_root_password() {
    kubectl_scoped get secret "${PXC_ROOT_SECRET}" \
        -n "${NAMESPACE}" \
        -o jsonpath="{.data.${PXC_ROOT_SECRET_KEY}}" |
        base64 -d
}

###############################################################################
# PXC MEMBER HEALTH
###############################################################################

check_pxc_member() {
    local pod="$1"

    kubectl_scoped get pod "${pod}" \
        -n "${NAMESPACE}" >/dev/null 2>&1 || {
        echo "[WARN] ${pod}: Pod not found"
        return 1
    }

    local container_ready
    container_ready="$(
        kubectl_scoped get pod "${pod}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.status.containerStatuses[?(@.name=="pxc")].ready}'
    )"

    if [[ "${container_ready}" != "true" ]]; then
        echo "[WARN] ${pod}: pxc container not Ready"
        return 1
    fi

    local password
    password="$(get_pxc_root_password)"

    if [[ -z "${password}" ]]; then
        echo "[WARN] ${pod}: PXC root password unavailable"
        return 1
    fi

    local result

    result="$(
        kubectl_scoped exec \
            -n "${NAMESPACE}" \
            "${pod}" \
            -c pxc -- \
            env MYSQL_ROOT_PASSWORD="${password}" \
            sh -c '
                mysql \
                  -h127.0.0.1 \
                  -P3306 \
                  -uroot \
                  -p"${MYSQL_ROOT_PASSWORD}" \
                  -N \
                  -B \
                  -e "
                    SELECT
                      @@hostname,
                      (SELECT VARIABLE_VALUE
                       FROM performance_schema.global_status
                       WHERE VARIABLE_NAME=\"wsrep_local_state_comment\"),
                      (SELECT VARIABLE_VALUE
                       FROM performance_schema.global_status
                       WHERE VARIABLE_NAME=\"wsrep_cluster_status\"),
                      (SELECT VARIABLE_VALUE
                       FROM performance_schema.global_status
                       WHERE VARIABLE_NAME=\"wsrep_ready\");
                  "
            ' 2>/dev/null
    )" || {
        unset password
        echo "[WARN] ${pod}: MySQL connection failed"
        return 1
    }

    unset password

    local hostname
    local state
    local cluster
    local ready

    IFS=$'\t' read -r hostname state cluster ready <<< "${result}"

    if [[ "${state}" != "Synced" ||
          "${cluster}" != "Primary" ||
          "${ready}" != "ON" ]]
    then
        echo "[WARN] ${pod}: WSREP unhealthy"
        echo "       state=${state:-<empty>}"
        echo "       cluster=${cluster:-<empty>}"
        echo "       ready=${ready:-<empty>}"
        return 1
    fi

    echo "[OK] ${pod}: Synced / Primary / wsrep_ready=ON"
    return 0
}

###############################################################################
# WAIT FOR PXC HEALTH
###############################################################################

wait_for_pxc_health() {
    local reason="$1"
    local timeout="${2:-1800}"

    echo
    echo "[INFO] Waiting for PXC health after ${reason}..."

    local desired_size
    desired_size="$(get_pxc_size)"

    [[ "${desired_size}" =~ ^[0-9]+$ ]] || {
        echo "[ERROR] Invalid PXC size: ${desired_size}"
        return 1
    }

    local start
    start="$(date +%s)"

    while true; do
        local elapsed
        elapsed=$(( $(date +%s) - start ))

        local healthy=0
        local ordinal

        for (( ordinal=0; ordinal<desired_size; ordinal++ )); do
            local pod="${PXC_NAME}-pxc-${ordinal}"

            if check_pxc_member "${pod}"; then
                healthy=$((healthy + 1))
            fi
        done

        echo "[INFO] PXC health: ${healthy}/${desired_size} (${elapsed}s)"

        if [[ "${healthy}" -eq "${desired_size}" ]]; then
            echo "[OK] All PXC members are healthy"
            return 0
        fi

        if (( elapsed >= timeout )); then
            echo "[ERROR] PXC health did not converge within ${timeout}s"
            return 1
        fi

        sleep 10
    done
}

###############################################################################
# PREFLIGHT
#
# Accept:
#
#   chart 1.17.0 + Operator 1.19.1
#
# OR:
#
#   chart 1.20.0 + Operator 1.19.1
#
# The second state is the state produced by the successful Helm chart upgrade
# from the previous run.
###############################################################################

preflight() {
    echo
    echo "[STEP 1] Preflight"

    require_commands

    kubectl_scoped get namespace "${NAMESPACE}" >/dev/null
    helm status "${HELM_RELEASE}" -n "${NAMESPACE}" >/dev/null
    kubectl_scoped get pxc "${PXC_NAME}" -n "${NAMESPACE}" >/dev/null

    local chart
    local operator_deployment
    local operator_image
    local cr_version

    chart="$(get_helm_chart)"
    operator_deployment="$(get_operator_deployment)"
    operator_image="$(get_operator_image "${operator_deployment}")"

    cr_version="$(
        kubectl_scoped get pxc "${PXC_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.spec.crVersion}'
    )"

    echo "[INFO] Helm chart   : ${chart}"
    echo "[INFO] Operator     : ${operator_image}"
    echo "[INFO] CR           : ${cr_version}"

    [[ "${chart}" == \
        "${HELM_CHART}-${CURRENT_HELM_CHART_VERSION}" ||
        "${chart}" == \
        "${HELM_CHART}-${TARGET_HELM_CHART_VERSION}" ]] || {
        echo "[ERROR] Unexpected Helm chart: ${chart}"
        exit 1
    }

    [[ "${operator_image}" == \
        "percona/percona-xtradb-cluster-operator:${CURRENT_OPERATOR_VERSION}" ||
        "${operator_image}" == \
        "${TARGET_OPERATOR_IMAGE}" ]] || {
        echo "[ERROR] Unexpected Operator image: ${operator_image}"
        exit 1
    }

    [[ "${cr_version}" == "${TARGET_OPERATOR_VERSION}" ]] || {
        echo "[ERROR] Expected CR crVersion ${TARGET_OPERATOR_VERSION}"
        echo "        Actual: ${cr_version}"
        exit 1
    }

    wait_for_pxc_health "preflight" 300

    echo "[OK] Preflight passed"
}

###############################################################################
# BACKUP
###############################################################################

capture_state() {
    echo
    echo "[STEP 2] Capture current Helm and PXC state"

    mkdir -p "${BACKUP_DIR}"

    helm get values "${HELM_RELEASE}" \
        -n "${NAMESPACE}" \
        -a \
        -o yaml \
        > "${BACKUP_DIR}/helm-values-before.yaml"

    helm get manifest "${HELM_RELEASE}" \
        -n "${NAMESPACE}" \
        > "${BACKUP_DIR}/helm-manifest-before.yaml"

    helm status "${HELM_RELEASE}" \
        -n "${NAMESPACE}" \
        -o yaml \
        > "${BACKUP_DIR}/helm-status-before.yaml"

    kubectl_scoped get pxc "${PXC_NAME}" \
        -n "${NAMESPACE}" \
        -o yaml \
        > "${BACKUP_DIR}/pxc-before.yaml"

    kubectl_scoped get crd perconaxtradbclusters.pxc.percona.com \
        -o yaml \
        > "${BACKUP_DIR}/pxc-crd-before.yaml"

    echo "[OK] Current state captured:"
    echo "     ${BACKUP_DIR}"
}

###############################################################################
# HELM REPOSITORY
###############################################################################

prepare_helm_repository() {
    echo
    echo "[STEP 3] Prepare Percona Helm repository"

    if ! helm repo list |
        awk '$1 == "'"${HELM_REPOSITORY}"'" {found=1} END {exit(found ? 0 : 1)}'
    then
        helm repo add \
            "${HELM_REPOSITORY}" \
            https://percona.github.io/percona-helm-charts/
    fi

    helm repo update

    helm show chart \
        "${HELM_REPOSITORY}/${HELM_CHART}" \
        --version "${TARGET_HELM_CHART_VERSION}" \
        >/dev/null

    echo "[OK] Target chart ${HELM_CHART}-${TARGET_HELM_CHART_VERSION} is available"
}

###############################################################################
# CRD
###############################################################################

apply_crd() {
    echo
    echo "[STEP 4] Apply Percona ${TARGET_OPERATOR_VERSION} CRD"

    kubectl_scoped apply \
        --server-side \
        --force-conflicts \
        -f "${CRD_URL}"

    echo "[OK] CRD applied"
}

###############################################################################
# RBAC
###############################################################################

apply_rbac() {
    echo
    echo "[STEP 5] Apply Percona ${TARGET_OPERATOR_VERSION} RBAC"

    kubectl_scoped apply \
        --server-side \
        -f "${RBAC_URL}"

    echo "[OK] RBAC applied"
}

###############################################################################
# HELM UPGRADE
#
# IMPORTANT:
#
# The existing Helm values contain the old Operator image.
#
# Reusing those values without an explicit image override would leave:
#
#     chart = 1.20.0
#     image = 1.19.1
#
# Therefore --set image=...:1.20.0 is intentional and required.
#
# macOS TEMP FILE:
#
# macOS mktemp handles templates differently from GNU/Linux mktemp. The
# previous "mktemp ...XXXXXXXXXX.yaml" approach can collide on macOS.
#
# "mktemp -t pxc-operator-values" is the portable macOS form we use here.
###############################################################################

upgrade_helm_release() {
    echo
    echo "[STEP 6] Converge Helm chart and Operator image to 1.20.0"

    local values_file
    values_file="$(mktemp -t pxc-operator-values)"

    cleanup_values_file() {
        rm -f "${values_file}"
    }

    trap cleanup_values_file EXIT

    helm get values "${HELM_RELEASE}" \
        -n "${NAMESPACE}" \
        -a \
        -o yaml \
        > "${values_file}"

    helm upgrade \
        "${HELM_RELEASE}" \
        "${HELM_REPOSITORY}/${HELM_CHART}" \
        --namespace "${NAMESPACE}" \
        --version "${TARGET_HELM_CHART_VERSION}" \
        --values "${values_file}" \
        --set "image=${TARGET_OPERATOR_IMAGE}" \
        --force-conflicts \
        --wait \
        --timeout 10m

    cleanup_values_file
    trap - EXIT

    local chart
    local operator_deployment
    local operator_image

    chart="$(get_helm_chart)"
    operator_deployment="$(get_operator_deployment)"
    operator_image="$(get_operator_image "${operator_deployment}")"

    [[ "${chart}" == \
        "${HELM_CHART}-${TARGET_HELM_CHART_VERSION}" ]] || {
        echo "[ERROR] Helm chart did not converge"
        echo "        Expected: ${HELM_CHART}-${TARGET_HELM_CHART_VERSION}"
        echo "        Actual  : ${chart}"
        exit 1
    }

    [[ "${operator_image}" == "${TARGET_OPERATOR_IMAGE}" ]] || {
        echo "[ERROR] Operator image did not converge"
        echo "        Expected: ${TARGET_OPERATOR_IMAGE}"
        echo "        Actual  : ${operator_image}"
        exit 1
    }

    echo "[OK] Helm chart : ${chart}"
    echo "[OK] Operator   : ${operator_image}"

    kubectl_scoped rollout status \
        deployment/"${operator_deployment}" \
        -n "${NAMESPACE}" \
        --timeout=600s

    wait_for_pxc_health "Operator image upgrade" 600
}

###############################################################################
# PXC COMPONENT VERSION CONVERGENCE
###############################################################################

converge_pxc_components() {
    echo
    echo "[STEP 7] Converge PXC 1.20.0 component images"

    kubectl_scoped patch pxc "${PXC_NAME}" \
        -n "${NAMESPACE}" \
        --type='merge' \
        -p "{
          \"spec\": {
            \"crVersion\": \"${TARGET_OPERATOR_VERSION}\",
            \"updateStrategy\": \"${TARGET_UPDATE_STRATEGY}\",
            \"upgradeOptions\": {
              \"apply\": \"${TARGET_UPGRADE_APPLY}\"
            },
            \"initContainer\": {
              \"image\": \"${TARGET_INITCONTAINER_IMAGE}\"
            },
            \"pxc\": {
              \"image\": \"${TARGET_PXC_IMAGE}\"
            },
            \"backup\": {
              \"image\": \"${TARGET_BACKUP_IMAGE}\"
            },
            \"haproxy\": {
              \"image\": \"${TARGET_HAPROXY_IMAGE}\"
            },
            \"logcollector\": {
              \"image\": \"${TARGET_FLUENTBIT_IMAGE}\"
            }
          }
        }"

    echo "[OK] PXC desired state converged"
}

###############################################################################
# DATABASE RECONCILIATION
###############################################################################

reconcile_pxc() {
    echo
    echo "[STEP 8] Reconcile PXC"

    wait_for_pxc_health "1.20.0 component image convergence" 1800
}

###############################################################################
# FINAL VALIDATION
###############################################################################

validate_final_state() {
    echo
    echo "[STEP 9] Validate final state"

    local chart
    local operator_deployment
    local operator_image
    local cr_version
    local initcontainer_image
    local pxc_image
    local backup_image
    local haproxy_image
    local fluentbit_image

    chart="$(get_helm_chart)"
    operator_deployment="$(get_operator_deployment)"
    operator_image="$(get_operator_image "${operator_deployment}")"

    cr_version="$(
        kubectl_scoped get pxc "${PXC_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.spec.crVersion}'
    )"

    initcontainer_image="$(
        kubectl_scoped get pxc "${PXC_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.spec.initContainer.image}'
    )"

    pxc_image="$(
        kubectl_scoped get pxc "${PXC_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.spec.pxc.image}'
    )"

    backup_image="$(
        kubectl_scoped get pxc "${PXC_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.spec.backup.image}'
    )"

    haproxy_image="$(
        kubectl_scoped get pxc "${PXC_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.spec.haproxy.image}'
    )"

    fluentbit_image="$(
        kubectl_scoped get pxc "${PXC_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.spec.logcollector.image}'
    )"

    echo
    printf '%-18s %s\n' "Helm chart" "${chart}"
    printf '%-18s %s\n' "Operator" "${operator_image}"
    printf '%-18s %s\n' "CR" "${cr_version}"
    printf '%-18s %s\n' "InitContainer" "${initcontainer_image}"
    printf '%-18s %s\n' "PXC" "${pxc_image}"
    printf '%-18s %s\n' "XtraBackup" "${backup_image}"
    printf '%-18s %s\n' "HAProxy" "${haproxy_image}"
    printf '%-18s %s\n' "Fluent Bit" "${fluentbit_image}"

    [[ "${chart}" == "${HELM_CHART}-${TARGET_HELM_CHART_VERSION}" ]] || {
        echo "[ERROR] Helm chart mismatch"
        return 1
    }

    [[ "${operator_image}" == "${TARGET_OPERATOR_IMAGE}" ]] || {
        echo "[ERROR] Operator image mismatch"
        return 1
    }

    [[ "${cr_version}" == "${TARGET_OPERATOR_VERSION}" ]] || {
        echo "[ERROR] CR version mismatch"
        return 1
    }

    [[ "${initcontainer_image}" == "${TARGET_INITCONTAINER_IMAGE}" ]] || {
        echo "[ERROR] initContainer image mismatch"
        return 1
    }

    [[ "${pxc_image}" == "${TARGET_PXC_IMAGE}" ]] || {
        echo "[ERROR] PXC image mismatch"
        return 1
    }

    [[ "${backup_image}" == "${TARGET_BACKUP_IMAGE}" ]] || {
        echo "[ERROR] XtraBackup image mismatch"
        return 1
    }

    [[ "${haproxy_image}" == "${TARGET_HAPROXY_IMAGE}" ]] || {
        echo "[ERROR] HAProxy image mismatch"
        return 1
    }

    [[ "${fluentbit_image}" == "${TARGET_FLUENTBIT_IMAGE}" ]] || {
        echo "[ERROR] Fluent Bit image mismatch"
        return 1
    }

    wait_for_pxc_health "final validation" 600

    echo "[OK] Operator and PXC component versions are aligned"
}

###############################################################################
# MAIN
###############################################################################

main() {
    echo
    echo "============================================================"
    echo " PERCONA XTRADB CLUSTER OPERATOR 1.20.0 HELM UPGRADE"
    echo "============================================================"
    echo "[INFO] Context        : ${KUBE_CONTEXT}"
    echo "[INFO] Namespace      : ${NAMESPACE}"
    echo "[INFO] Release        : ${HELM_RELEASE}"
    echo "[INFO] Current chart  : ${HELM_CHART}-${CURRENT_HELM_CHART_VERSION}"
    echo "[INFO] Target chart   : ${HELM_CHART}-${TARGET_HELM_CHART_VERSION}"
    echo "[INFO] Current image  : ${CURRENT_OPERATOR_VERSION}"
    echo "[INFO] Target image   : ${TARGET_OPERATOR_VERSION}"
    echo "[INFO] PXC            : ${PXC_NAME}"
    echo "============================================================"

    preflight
    capture_state
    prepare_helm_repository
    apply_crd
    apply_rbac
    upgrade_helm_release
    converge_pxc_components
    reconcile_pxc
    validate_final_state

    echo
    echo "============================================================"
    echo " STATUS: UPGRADE COMPLETE"
    echo "============================================================"
}

main "$@"
