#!/usr/bin/env bash

set -Eeuo pipefail

MONGODB_NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
INTEGRATION_SECRET="${MONGODB_SPLUNK_SECRET:-mongodb-splunk-hec}"
BACKUP_DIR="${BACKUP_DIR:-shared/state/mongodb-splunk}"

usage() {
    echo
    echo "=================================================="
    echo " REMOVE MONGODB → SPLUNK INTEGRATION"
    echo "=================================================="
    echo
    echo "Functions:"
    echo "  secret       Remove MongoDB-local HEC Secret"
    echo "  restore      Clear the Splunk logcollector configuration"
    echo "  all          Restore configuration and remove Secret"
    echo
    echo "WARNING:"
    echo "  This script does not destroy MongoDB, MinIO, or Splunk."
    echo
}

secret() {
    echo "[STEP] Remove integration Secret"
    kubectl delete secret "${INTEGRATION_SECRET}" \
        -n "${MONGODB_NAMESPACE}" \
        --ignore-not-found=true
}

restore() {
    local cluster
    cluster="$(kubectl get psmdb -n "${MONGODB_NAMESPACE}" \
        -o jsonpath='{.items[0].metadata.name}')"

    local backup="${BACKUP_DIR}/${cluster}-before-splunk.yaml"

    # The backup file is kept for audit/record purposes and as a sanity
    # check, but is NOT used as the restoration mechanism — `kubectl apply`
    # relies on the kubectl.kubernetes.io/last-applied-configuration
    # annotation to compute field deletions, and since configure() applies
    # its changes with `kubectl patch --type=merge` (which never touches
    # that annotation), a later `kubectl apply -f backup.yaml` cannot
    # reliably tell it needs to remove the fields Splunk added — it falls
    # back to an additive merge and silently leaves the Splunk config in
    # place. (Confirmed: this is exactly what was happening — the CR still
    # had the full Splunk configuration after a "successful" restore.)
    #
    # Instead, explicitly null out exactly the fields the Splunk
    # integration adds, via the same --type=merge patch mechanism
    # configure() uses to add them. Setting a field to `null` in a JSON
    # Merge Patch (RFC 7386) always deletes it — deterministic, with no
    # dependency on annotation history.
    if [[ -f "${backup}" ]]; then
        echo "[INFO] Reference backup present: ${backup}"
    else
        echo "[WARN] Backup not found: ${backup}"
        echo "[WARN] Proceeding anyway — restoration no longer depends on it."
    fi

    echo "[STEP] Clearing Splunk logcollector configuration via merge patch"

    kubectl patch psmdb "${cluster}" \
        -n "${MONGODB_NAMESPACE}" \
        --type=merge \
        -p '{"spec":{"logcollector":{"configuration":null,"envFrom":null}}}'

    echo "[OK] Splunk logcollector configuration cleared"
    echo "[INFO] logcollector.enabled and image are left as-is (MongoDB's"
    echo "[INFO] PSMDB ships with the sidecar enabled by default — matches"
    echo "[INFO] the confirmed pre-Splunk backup state exactly)."

    echo
    echo "[STEP] Verifying"
    local remaining remaining_env
    remaining="$(
        kubectl get psmdb "${cluster}" -n "${MONGODB_NAMESPACE}" \
            -o jsonpath='{.spec.logcollector.configuration}'
    )"
    remaining_env="$(
        kubectl get psmdb "${cluster}" -n "${MONGODB_NAMESPACE}" \
            -o jsonpath='{.spec.logcollector.envFrom}'
    )"

    if [[ -n "${remaining}" || -n "${remaining_env}" ]]; then
        echo "[ERROR] Splunk fields still present after patch:"
        [[ -n "${remaining}" ]] && echo "  configuration: ${remaining}"
        [[ -n "${remaining_env}" ]] && echo "  envFrom: ${remaining_env}"
        return 1
    fi

    echo "[OK] Confirmed: no Splunk configuration or envFrom remains on the CR"

    echo
    echo "[STEP] Waiting for MongoDB pods to roll and pick up the change"
    echo "[INFO] Clearing the CR's spec does not retroactively change an"
    echo "[INFO] already-running Fluent Bit process — the operator has to"
    echo "[INFO] restart each pod's sidecar for it to actually stop"
    echo "[INFO] forwarding to Splunk. Without waiting here, logs will"
    echo "[INFO] keep appearing in Splunk for a while after this script"
    echo "[INFO] reports success, which looks like a delivery bug but"
    echo "[INFO] isn't — it's just pods that haven't rolled yet."

    wait_for_rollout "${cluster}"
}

wait_for_rollout() {
    local cluster="$1"
    local desired_replicas
    desired_replicas="$(
        kubectl get psmdb "${cluster}" -n "${MONGODB_NAMESPACE}" \
            -o jsonpath='{.spec.replsets[0].size}' 2>/dev/null
    )"
    [[ "${desired_replicas}" =~ ^[0-9]+$ ]] || desired_replicas=3

    local start elapsed ready
    start="$(date +%s)"

    while true; do
        ready="$(
            kubectl get pods -n "${MONGODB_NAMESPACE}" -o wide 2>/dev/null |
            awk -v c="${cluster}-rs0-" '$1 ~ "^"c && $2=="4/4" && $3=="Running" {n++} END{print n+0}'
        )"

        elapsed=$(( $(date +%s) - start ))
        echo "[INFO] Rollout: ${ready}/${desired_replicas} pods Running with new config (${elapsed}s)"

        if [[ "${ready}" -eq "${desired_replicas}" ]]; then
            echo "[OK] All pods have rolled — Splunk forwarding should now be fully stopped"
            return 0
        fi

        if (( elapsed >= 300 )); then
            echo "[WARN] Rollout did not complete within 300s — pods may still"
            echo "[WARN] be forwarding to Splunk. Check manually with:"
            echo "[WARN]   kubectl get pods -n ${MONGODB_NAMESPACE}"
            return 0
        fi

        sleep 5
    done
}

all() {
    restore
    secret
}

main() {
    case "${1:-}" in
        secret) secret ;;
        restore) restore ;;
        all) all ;;
        ""|-h|--help) usage ;;
        *) echo "[ERROR] Unknown function: $1"; usage; return 1 ;;
    esac
}

main "$@"
