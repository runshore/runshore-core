#!/usr/bin/env bash
set -Eeuo pipefail

MONGODB_NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"
SPLUNK_SERVICE="${SPLUNK_SERVICE:-splunk-s1-standalone-service}"

usage() {
    echo
    echo "=================================================="
    echo " MONGODB → SPLUNK DISCOVERY"
    echo "=================================================="
    echo
    echo "Functions:"
    echo "  psmdb        Discover PSMDB"
    echo "  pods         Discover PSMDB replica-set pods"
    echo "  containers   Discover MongoDB containers"
    echo "  logcollector Discover Fluent Bit configuration"
    echo "  splunk       Discover Splunk HEC"
    echo "  all          Run all discovery functions"
    echo
}

get_psmdb_name() {
    kubectl get psmdb -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.items[0].metadata.name}'
}

get_mongodb_pod() {
    local cluster="$1"
    kubectl get pod "${cluster}-rs0-0" -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.metadata.name}'
}

psmdb() {
    local cluster
    cluster="$(get_psmdb_name)"

    echo
    echo "[DISCOVERY] PSMDB"
    kubectl get psmdb "${cluster}" -n "${MONGODB_NAMESPACE}" -o wide

    echo
    kubectl get psmdb "${cluster}" -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.spec.logcollector}' | jq .
}

pods() {
    local cluster
    cluster="$(get_psmdb_name)"

    echo
    echo "[DISCOVERY] PSMDB replica-set pods"
    kubectl get pods -n "${MONGODB_NAMESPACE}" -o wide |
        awk -v prefix="${cluster}-rs0-" 'NR == 1 || $1 ~ "^" prefix'
}

containers() {
    local cluster pod
    cluster="$(get_psmdb_name)"
    pod="$(get_mongodb_pod "${cluster}")"

    echo
    echo "[DISCOVERY] Containers in ${pod}"
    kubectl get pod "${pod}" -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{range .spec.containers[*]}{.name}{" image="}{.image}{"\n"}{end}'

    echo
    kubectl get pod "${pod}" -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.spec.containers[?(@.name=="logs")].name}' |
        grep -qx logs &&
        echo "[OK] Percona Fluent Bit logs sidecar found"
}

logcollector() {
    local cluster pod image
    cluster="$(get_psmdb_name)"
    pod="$(get_mongodb_pod "${cluster}")"
    image="$(kubectl get pod "${pod}" -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.spec.containers[?(@.name=="logs")].image}')"

    echo
    echo "[DISCOVERY] Percona Fluent Bit"
    echo "[INFO] PSMDB: ${cluster}"
    echo "[INFO] Pod: ${pod}"
    echo "[INFO] Image: ${image}"

    kubectl get psmdb "${cluster}" -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.spec.logcollector}' | jq .

    echo
    kubectl exec -n "${MONGODB_NAMESPACE}" "${pod}" -c logs -- \
        /opt/fluent-bit/bin/fluent-bit --version

    echo
    kubectl exec -n "${MONGODB_NAMESPACE}" "${pod}" -c logs -- \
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
    psmdb
    pods
    containers
    logcollector
    splunk
}

main() {
    case "${1:-}" in
        psmdb) psmdb ;;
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
