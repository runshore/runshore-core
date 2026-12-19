#!/usr/bin/env bash
#
# sybase_collector_reload.sh
#
# The Sybase pod's log collector (container sybase-splunk-collector) reads the Splunk HEC token
# from the sybase-splunk-hec Secret only when it starts. When the Secret changes (Splunk deployed
# after Sybase, Splunk redeployed, Splunk REGISTER), only that container is restarted -- ASE keeps
# running. No-op when the collector already has the current token, or there is no Sybase pod.
#
# Usage: source sybase_collector_reload.sh; dbplat_sybase_collector_reload <namespace> <secret>
# Never prints token values. Always returns 0 (logging must not fail a deploy or registration).

dbplat_sybase_collector_reload() {
    local ns="${1:-sybase}" secret="${2:-sybase-splunk-hec}" c="sybase-splunk-collector"
    local pod want have rc0 rc i
    pod="$(kubectl get pods -n "${ns}" -l app.kubernetes.io/instance=platform-sybase \
        --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
    [[ -n "${pod}" ]] || return 0
    want="$(kubectl get secret "${secret}" -n "${ns}" -o jsonpath='{.data.sybase_hec_token}' 2>/dev/null | base64 -d 2>/dev/null || true)"
    have="$(kubectl exec -n "${ns}" "${pod}" -c "${c}" -- sh -c 'printf %s "${sybase_hec_token:-}"' 2>/dev/null || true)"
    if [[ -z "${want}" || "${want}" == "${have}" ]]; then
        echo "[OK] Sybase log collector already uses the current Splunk token."
        return 0
    fi
    rc0="$(kubectl get pod "${pod}" -n "${ns}" -o jsonpath="{.status.containerStatuses[?(@.name==\"${c}\")].restartCount}" 2>/dev/null || true)"
    echo "[INFO] Restarting the Sybase log collector so it uses the current Splunk token (ASE keeps running)."
    kubectl exec -n "${ns}" "${pod}" -c "${c}" -- sh -c 'kill -TERM 1' >/dev/null 2>&1 || true
    for i in $(seq 1 30); do
        rc="$(kubectl get pod "${pod}" -n "${ns}" -o jsonpath="{.status.containerStatuses[?(@.name==\"${c}\")].restartCount}" 2>/dev/null || true)"
        if [[ "${rc:-0}" =~ ^[0-9]+$ ]] && (( ${rc:-0} > ${rc0:-0} )); then
            echo "[PASS] Sybase log collector restarted with the current Splunk token."
            return 0
        fi
        sleep 2
    done
    echo "[WARN] The Sybase log collector did not restart within 60s; Splunk may keep using the old token until the Sybase pod restarts."
    return 0
}
