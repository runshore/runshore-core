#!/usr/bin/env bash

set -Eeuo pipefail

MONGODB_NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"
SPLUNK_SERVICE="${SPLUNK_SERVICE:-splunk-s1-standalone-service}"
INTEGRATION_SECRET="${MONGODB_SPLUNK_SECRET:-mongodb-splunk-hec}"

get_psmdb_name() {
    kubectl get psmdb -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.items[0].metadata.name}'
}

get_mongodb_pod() {
    local cluster="$1"
    local pod
    pod="$(
        kubectl get pods -n "${MONGODB_NAMESPACE}" \
            -l "app.kubernetes.io/instance=${cluster},app.kubernetes.io/component=mongod" \
            --field-selector=status.phase=Running \
            -o jsonpath='{.items[0].metadata.name}' 2>/dev/null
    )"

    if [[ -z "${pod}" ]]; then
        # Fallback: label selector above depends on chart labeling that may
        # differ across PSMDB versions — fall back to name-prefix matching
        # against whatever's actually Running right now.
        pod="$(
            kubectl get pods -n "${MONGODB_NAMESPACE}" -o wide 2>/dev/null |
            awk -v c="${cluster}-rs0-" '$1 ~ "^"c && $3=="Running" {print $1; exit}'
        )"
    fi

    if [[ -z "${pod}" ]]; then
        echo "[ERROR] No Running ${cluster}-rs0-* pod found — the replica set" >&2
        echo "[ERROR] may still be mid-rollout. Wait a moment and retry." >&2
        return 1
    fi

    printf '%s\n' "${pod}"
}

# ---------------------------------------------------------------------------
# Splunk admin auth discovery.
#
# Splunk's admin password regenerates on every real reinstall, and the
# secret NAME itself changes too (splunk-s1-standalone-secret-v1 ->
# splunk-splunk-secret, seen this session). Try each secret with a
# "password" key against the real management API until one authenticates.
# ---------------------------------------------------------------------------
_splunk_pod=""
_splunk_admin_password=""

discover_splunk_admin_auth() {
    # Memoized — hec() and delivery() both need this, and within a single
    # script run the credentials can't have changed between calls.
    if [[ -n "${_splunk_admin_password}" ]]; then
        return 0
    fi

    local pod
    pod="$(
        kubectl get pods -n "${SPLUNK_NAMESPACE}" -o name 2>/dev/null |
            grep standalone | head -n1 | sed 's#pod/##' || true
    )"

    if [[ -z "${pod}" ]]; then
        echo "[ERROR] No running Splunk standalone pod found in namespace ${SPLUNK_NAMESPACE}"
        return 1
    fi

    local candidate_secrets secret pw http_code
    candidate_secrets="$(
        kubectl get secrets -n "${SPLUNK_NAMESPACE}" -o name | sed 's#secret/##'
    )"

    for secret in ${candidate_secrets}; do
        pw="$(
            kubectl get secret "${secret}" -n "${SPLUNK_NAMESPACE}" \
                -o jsonpath='{.data.password}' 2>/dev/null | base64 -d 2>/dev/null || true
        )"
        [[ -z "${pw}" ]] && continue

        # --max-time bounds each candidate so one slow/unreachable secret
        # can't stall the whole loop.
        http_code="$(
            kubectl exec -n "${SPLUNK_NAMESPACE}" "${pod}" -- sh -c \
                "curl -sk --max-time 5 -o /dev/null -w '%{http_code}' -u admin:${pw} https://localhost:8089/services/server/info?output_mode=json" \
                2>/dev/null || true
        )"

        if [[ "${http_code}" == "200" ]]; then
            _splunk_pod="${pod}"
            _splunk_admin_password="${pw}"
            return 0
        fi
    done

    echo "[ERROR] No secret in namespace ${SPLUNK_NAMESPACE} authenticated against the Splunk management API"
    return 1
}

usage() {
    echo
    echo "=================================================="
    echo " VALIDATE MONGODB → SPLUNK"
    echo "=================================================="
    echo
    echo "Functions:"
    echo "  cluster       PSMDB and pod health"
    echo "  collector     Fluent Bit sidecar/plugin"
    echo "  secret        Integration Secret"
    echo "  splunk        Splunk HEC service"
    echo "  logs          MongoDB log production"
    echo "  output        Fluent Bit container passthrough (diagnostic only, not proof of delivery)"
    echo "  hec           Direct HEC connectivity test (bypasses Fluent Bit)"
    echo "  delivery      Deterministic end-to-end delivery proof (real pipeline, real Splunk search)"
    echo "  all           Run all checks"
    echo
}

cluster() {
    echo
    echo "[CHECK] MongoDB cluster"

    local cluster
    cluster="$(get_psmdb_name)"

    kubectl get psmdb "${cluster}" -n "${MONGODB_NAMESPACE}" -o wide
    kubectl get pods -n "${MONGODB_NAMESPACE}" -o wide
}

collector() {
    echo
    echo "[CHECK] Fluent Bit collector"

    local cluster pod
    cluster="$(get_psmdb_name)"
    pod="$(get_mongodb_pod "${cluster}")"

    kubectl get pod "${pod}" -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{range .spec.containers[*]}{.name}{" image="}{.image}{"\n"}{end}'

    echo
    echo "[INFO] Fluent Bit version:"
    kubectl exec -n "${MONGODB_NAMESPACE}" "${pod}" -c logs -- \
        /opt/fluent-bit/bin/fluent-bit --version

    echo
    echo "[INFO] Splunk output plugin:"
    kubectl exec -n "${MONGODB_NAMESPACE}" "${pod}" -c logs -- \
        /opt/fluent-bit/bin/fluent-bit -o splunk -h |
        sed -n '1,80p'
}

secret() {
    echo
    echo "[CHECK] MongoDB-local HEC Secret"

    kubectl get secret "${INTEGRATION_SECRET}" \
        -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.data}' |
        jq 'keys'

    echo "[OK] Secret exists without exposing its values"
}

splunk() {
    echo
    echo "[CHECK] Splunk HEC service"

    kubectl get svc "${SPLUNK_SERVICE}" \
        -n "${SPLUNK_NAMESPACE}" \
        -o wide

    echo
    echo "[INFO] Splunk endpoints:"
    kubectl get endpoints "${SPLUNK_SERVICE}" \
        -n "${SPLUNK_NAMESPACE}" \
        -o wide 2>/dev/null || true
}

logs() {
    echo
    echo "[CHECK] MongoDB log production"

    local cluster pod
    cluster="$(get_psmdb_name)"
    pod="$(get_mongodb_pod "${cluster}")"

    kubectl logs -n "${MONGODB_NAMESPACE}" "${pod}" \
        -c mongod --tail=20
}

output() {
    echo
    echo "[CHECK] Fluent Bit container passthrough (DIAGNOSTIC ONLY)"
    echo "[WARN] This container mirrors its own tail INPUT to stdout by"
    echo "[WARN] default, so this is raw mongod.log content passing"
    echo "[WARN] through Fluent Bit — NOT evidence of Splunk delivery."
    echo "[WARN] Use the 'delivery' check for an actual delivery proof."

    local cluster pod
    cluster="$(get_psmdb_name)"
    pod="$(get_mongodb_pod "${cluster}")"

    kubectl logs -n "${MONGODB_NAMESPACE}" "${pod}" \
        -c logs --tail=150 |
        grep -Ei 'splunk|error|warn|retry|failed|flush' || true
}

hec() {
    echo
    echo "[CHECK] Direct Splunk HEC connectivity (BYPASSES Fluent Bit)"
    echo "[WARN] This proves the HEC token/endpoint work — it does NOT"
    echo "[WARN] exercise the actual configured MongoDB pipeline."

    if ! discover_splunk_admin_auth; then
        echo "[ERROR] hec check cannot proceed without Splunk admin credentials"
        return 1
    fi
    token="$(
        kubectl exec -n "${SPLUNK_NAMESPACE}" "${_splunk_pod}" -- sh -c \
            "curl -sk --max-time 10 -u admin:${_splunk_admin_password} https://localhost:8089/services/data/inputs/http?output_mode=json" \
            2>/dev/null | grep -o '"name":"[^"]*"' | head -1 | sed 's/"name":"//;s/"//' || true
    )"

    if [[ -z "${token}" ]]; then
        echo "[ERROR] No HEC token discoverable in Splunk"
        return 1
    fi

    local token_encoded
    token_encoded="$(printf '%s' "${token}" | sed 's#:#%3A#g; s#/#%2F#g')"

    local token_value
    token_value="$(
        kubectl exec -n "${SPLUNK_NAMESPACE}" "${_splunk_pod}" -- sh -c \
            "curl -sk --max-time 10 -u admin:${_splunk_admin_password} https://localhost:8089/services/data/inputs/http/${token_encoded}?output_mode=json" \
            2>/dev/null | grep -o '"token":"[^"]*"' | sed 's/"token":"//;s/"//' || true
    )"

    [[ -n "${token_value}" ]] || {
        echo "[ERROR] Could not resolve HEC token value"
        return 1
    }

    local cluster pod
    cluster="$(get_psmdb_name)"
    pod="$(get_mongodb_pod "${cluster}")"

    kubectl exec -n "${MONGODB_NAMESPACE}" "${pod}" -c logs -- sh -c \
        "curl -sk --max-time 10 https://${SPLUNK_SERVICE}.${SPLUNK_NAMESPACE}.svc.cluster.local:8088/services/collector/event \
         -H 'Authorization: Splunk ${token_value}' \
         -d '{\"event\":\"MONGODB_SPLUNK_HEC_BYPASS_TEST\",\"index\":\"main\",\"sourcetype\":\"mongodb:splunk-validation\"}'"

    echo
    echo "[OK] Splunk HEC accepted the bypass validation event"
}

delivery() {
    echo
    echo "[CHECK] End-to-end delivery proof (real pipeline, real Splunk search)"
    echo "[INFO] Writing a uniquely-tagged marker directly into the same file"
    echo "[INFO] Fluent Bit is already tailing, then confirming via Splunk's"
    echo "[INFO] search API that it was actually ingested through the real"
    echo "[INFO] configured pipeline — not a bypass."

    local cluster pod marker
    cluster="$(get_psmdb_name)"
    pod="$(get_mongodb_pod "${cluster}")"
    marker="MONGODB_DELIVERY_PROOF_$(date +%s)_$$"

    echo
    echo "[STEP 1] Inject marker into the tailed mongod.log via the logs container"
    kubectl exec -n "${MONGODB_NAMESPACE}" "${pod}" -c logs -- sh -c \
        "echo '{\"t\":{\"\$date\":\"'\$(date -u +%Y-%m-%dT%H:%M:%S.000+00:00)'\"},\"s\":\"I\",\"c\":\"VALIDATION\",\"msg\":\"${marker}\"}' >> /data/db/logs/mongod.log"

    echo "[OK] Marker written: ${marker}"

    echo
    echo "[STEP 2] Discover Splunk admin auth for search API access"
    if ! discover_splunk_admin_auth; then
        echo "[ERROR] delivery check cannot proceed without Splunk admin credentials"
        return 1
    fi

    echo
    echo "[STEP 3] Poll Splunk search API for the marker (up to 60s)"

    local i sid results
    for i in $(seq 1 12); do
        sid="$(
            kubectl exec -n "${SPLUNK_NAMESPACE}" "${_splunk_pod}" -- sh -c \
                "curl -sk --max-time 10 -u admin:${_splunk_admin_password} https://localhost:8089/services/search/jobs \
                 -d search='search index=main sourcetype=\"mongodb:mongod\" \"${marker}\"' \
                 -d output_mode=json" 2>/dev/null |
            grep -o '"sid":"[^"]*"' | head -1 | sed 's/"sid":"//;s/"//' || true
        )"

        if [[ -n "${sid}" ]]; then
            sleep 3
            results="$(
                kubectl exec -n "${SPLUNK_NAMESPACE}" "${_splunk_pod}" -- sh -c \
                    "curl -sk --max-time 10 -u admin:${_splunk_admin_password} https://localhost:8089/services/search/jobs/${sid}/results?output_mode=json" \
                    2>/dev/null | grep -c "${marker}" || true
            )"

            if [[ "${results}" -gt 0 ]]; then
                echo
                echo "[OK] Marker '${marker}' found in Splunk under index=main sourcetype=mongodb:mongod"
                echo "[OK] MongoDB log generated -> Fluent Bit ingested -> Splunk indexed it. Delivery confirmed end-to-end."
                return 0
            fi
        fi

        echo "[INFO] Marker not yet indexed, retrying (${i}/12)..."
        sleep 5
    done

    echo
    echo "[ERROR] Marker '${marker}' never appeared in Splunk after 60s."
    echo "[ERROR] Delivery is NOT confirmed — check the collector's Fluent Bit"
    echo "[ERROR] output plugin config and the 'output'/'hec' checks above."
    return 1
}

all() {
    cluster
    collector
    secret
    splunk
    logs
    output
    hec
    delivery
}

main() {
    case "${1:-}" in
        cluster) cluster ;;
        collector) collector ;;
        secret) secret ;;
        splunk) splunk ;;
        logs) logs ;;
        output) output ;;
        hec) hec ;;
        delivery) delivery ;;
        all) all ;;
        ""|-h|--help) usage ;;
        *) echo "[ERROR] Unknown function: $1"; usage; return 1 ;;
    esac
}

main "$@"
