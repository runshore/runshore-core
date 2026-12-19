#!/usr/bin/env bash
set -Eeuo pipefail

MYSQL_NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"
SPLUNK_SERVICE="${SPLUNK_SERVICE:-splunk-s1-standalone-service}"

usage() {
    echo
    echo "=================================================="
    echo " MYSQL (PXC) → SPLUNK DISCOVERY"
    echo "=================================================="
    echo
    echo "Functions:"
    echo "  pxc          Discover PerconaXtraDBCluster"
    echo "  pods         Discover PXC pods"
    echo "  containers   Discover MySQL containers"
    echo "  logcollector Discover Fluent Bit configuration"
    echo "  splunk       Discover Splunk HEC"
    echo "  all          Run all discovery functions"
    echo
}

get_pxc_name() {
    kubectl get pxc -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.items[0].metadata.name}'
}

# PXC's own pod naming, confirmed this session from a real running
# cluster: <cluster>-pxc-0/1/2 -- NOT <cluster>-rs0-0 like PSMDB uses.
get_mysql_pod() {
    local cluster="$1"
    kubectl get pod "${cluster}-pxc-0" -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.metadata.name}'
}

pxc() {
    local cluster
    cluster="$(get_pxc_name)"
    echo
    echo "[DISCOVERY] PerconaXtraDBCluster"
    kubectl get pxc "${cluster}" -n "${MYSQL_NAMESPACE}" -o wide
    echo
    echo "[INFO] spec.logcollector (note: PXC's CRD, unlike PSMDB's,"
    echo "[INFO] has an explicit 'enabled' field -- check its value below,"
    echo "[INFO] the sidecar may not be running by default the way"
    echo "[INFO] MongoDB's is)."
    kubectl get pxc "${cluster}" -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.spec.logcollector}' | jq .
}

pods() {
    local cluster
    cluster="$(get_pxc_name)"
    echo
    echo "[DISCOVERY] PXC pods"
    kubectl get pods -n "${MYSQL_NAMESPACE}" -o wide |
        awk -v prefix="${cluster}-pxc-" 'NR == 1 || $1 ~ "^" prefix'
}

containers() {
    local cluster pod
    cluster="$(get_pxc_name)"
    pod="$(get_mysql_pod "${cluster}")"
    echo
    echo "[DISCOVERY] Containers in ${pod}"
    kubectl get pod "${pod}" -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{range .spec.containers[*]}{.name}{" image="}{.image}{"\n"}{end}'
    echo
    if kubectl get pod "${pod}" -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.spec.containers[?(@.name=="logs")].name}' |
        grep -qx logs
    then
        echo "[OK] Percona Fluent Bit logs sidecar found"
    else
        echo "[WARN] No 'logs' sidecar container found on this pod."
        echo "[WARN] logcollector.enabled may currently be false --"
        echo "[WARN] check the pxc() function's output above."
    fi
}

logcollector() {
    local cluster pod image
    cluster="$(get_pxc_name)"
    pod="$(get_mysql_pod "${cluster}")"

    image="$(kubectl get pod "${pod}" -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.spec.containers[?(@.name=="logs")].image}' 2>/dev/null || true)"

    echo
    echo "[DISCOVERY] Percona Fluent Bit (MySQL/PXC)"
    echo "[INFO] PXC: ${cluster}"
    echo "[INFO] Pod: ${pod}"
    echo "[INFO] Image: ${image:-<not present -- see containers() output>}"

    kubectl get pxc "${cluster}" -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.spec.logcollector}' | jq .

    if [[ -z "${image}" ]]; then
        echo
        echo "[INFO] Skipping fluent-bit binary checks -- sidecar not present."
        return 0
    fi

    echo
    kubectl exec -n "${MYSQL_NAMESPACE}" "${pod}" -c logs -- \
        /opt/fluent-bit/bin/fluent-bit --version

    echo
    kubectl exec -n "${MYSQL_NAMESPACE}" "${pod}" -c logs -- \
        /opt/fluent-bit/bin/fluent-bit -o splunk -h |
        sed -n '1,100p'
}

splunk() {
    echo
    echo "[DISCOVERY] Splunk HEC"
    kubectl get svc "${SPLUNK_SERVICE}" -n "${SPLUNK_NAMESPACE}" -o wide
    echo
    echo "DNS:"
    echo "${SPLUNK_SERVICE}.${SPLUNK_NAMESPACE}.svc.cluster.local:8088"
}

all() {
    pxc
    pods
    containers
    logcollector
    splunk
}

main() {
    case "${1:-}" in
        pxc) pxc ;;
        pods) pods ;;
        containers) containers ;;
        logcollector) logcollector ;;
        splunk) splunk ;;
        all) all ;;
        ""|-h|--help) usage ;;
        *) echo "[ERROR] Unknown function: $1"; usage; return 1 ;;
    esac
}

main "$@"
