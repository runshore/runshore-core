#!/usr/bin/env bash
# observability/pmm/lib/ensure_pmm_agent_auth.sh
#
# CONFIRMED ROOT CAUSE (this session): a fresh PMM server pod's
# /usr/local/percona/pmm/config/pmm-agent.yaml is written with EMPTY
# server.username / server.password:
#
#   server:
#       address: 127.0.0.1:8443
#       username: ""
#       password: ""
#
# `pmm-admin status` still reports "Connected: true" despite this --
# that check only exercises the local heartbeat channel, which doesn't
# enforce the same auth as the management API. Any call that actually
# DOES anything (e.g. `pmm-admin add mongodb`) hits
# POST /v1/management/services on 127.0.0.1:8443 and gets a flat 401
# from nginx, which pmm-admin reports as the generic, misleading
# "Unauthorized. Please check username and password." -- easy to
# mistake for a MongoDB credential problem (confirmed: this cost a
# long, wrong investigation into MongoDB credentials, replica-set
# health, and character-escaping before the real cause -- PMM's own
# agent never having valid server credentials -- was found via
# `pmm-admin --debug add mongodb`'s raw HTTP trace).
#
# Reproduced twice: once on the original PMM deploy, again after a
# full cluster reset redeployed PMM fresh. This is a real, repeatable
# gap in whatever writes pmm-agent.yaml's initial config -- not a
# one-off. Until that's fixed at the deploy-script source, this
# helper self-heals it at the point of use instead, so no PMM
# registration/validation script has to fail (or be manually patched
# via kubectl exec + sed, as it was live in this session) every time
# PMM gets redeployed.
#
# Usage:
#   source ".../observability/pmm/lib/ensure_pmm_agent_auth.sh"
#   ensure_pmm_agent_auth "<pmm_namespace>" "<pmm_pod_name>"
#
# Idempotent: does nothing (and prints [OK]) if credentials are
# already present and correct.

ensure_pmm_agent_auth() {
    local pmm_namespace="$1"
    local pmm_pod="$2"

    if [[ -z "${pmm_namespace}" || -z "${pmm_pod}" ]]; then
        echo "[ERROR] ensure_pmm_agent_auth: namespace and pod are required"
        return 1
    fi

    echo
    echo "[INFO] Checking PMM agent server auth (namespace=${pmm_namespace}, pod=${pmm_pod})"

    local current_username
    current_username="$(
        kubectl exec -n "${pmm_namespace}" "${pmm_pod}" -- \
            sh -c "grep -A2 '^server:' /usr/local/percona/pmm/config/pmm-agent.yaml | grep 'username:'" \
            2>/dev/null || true
    )"

    if [[ "${current_username}" == *'username: "admin"'* ]]; then
        echo "[OK] PMM agent server auth already configured"
        return 0
    fi

    echo "[WARN] PMM agent server auth is empty -- self-healing"
    echo "[INFO] (This is a known gap in the PMM deploy path -- see comment"
    echo "        block at the top of this file for details.)"

    local pmm_admin_password
    pmm_admin_password="$(
        kubectl get secret pmm-secret -n "${pmm_namespace}" \
            -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' 2>/dev/null |
        base64 --decode
    )"

    if [[ -z "${pmm_admin_password}" ]]; then
        echo "[ERROR] Could not retrieve PMM_ADMIN_PASSWORD from secret pmm-secret in namespace ${pmm_namespace}"
        return 1
    fi

    kubectl exec -n "${pmm_namespace}" "${pmm_pod}" -- \
        sed -i \
        "s/username: \"\"/username: \"admin\"/; s/password: \"\"/password: \"${pmm_admin_password}\"/" \
        /usr/local/percona/pmm/config/pmm-agent.yaml

    echo "[INFO] Restarting PMM pod to pick up the corrected config"
    kubectl delete pod -n "${pmm_namespace}" "${pmm_pod}"

    echo "[INFO] Waiting for PMM pod to come back up"
    local waited=0
    local timeout=120

    while true; do
        local phase
        phase="$(
            kubectl get pod -n "${pmm_namespace}" "${pmm_pod}" \
                -o jsonpath='{.status.phase}' 2>/dev/null || true
        )"

        if [[ "${phase}" == "Running" ]]; then
            local ready
            ready="$(
                kubectl get pod -n "${pmm_namespace}" "${pmm_pod}" \
                    -o jsonpath='{.status.containerStatuses[0].ready}' 2>/dev/null || true
            )"
            [[ "${ready}" == "true" ]] && break
        fi

        sleep 3
        waited=$((waited + 3))

        if [[ "${waited}" -ge "${timeout}" ]]; then
            echo "[ERROR] PMM pod did not become ready within ${timeout}s after restart"
            return 1
        fi
    done

    echo "[OK] PMM agent server auth self-healed and pod is ready"
}
