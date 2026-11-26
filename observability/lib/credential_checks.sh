#!/usr/bin/env bash
###############################################################################
# observability/lib/credential_checks.sh -- VALIDATE proves the monitoring
# credentials are ACCEPTED, not just present (same rule for every tool).
#
#   New Relic : agent logs show no rejected licence (403 / invalid licence)
#   PMM       : the PMM server accepts the ADMIN token (PMM_SERVER_TOKEN)
#   Splunk    : Splunk accepts a test event on HEC (Docker already did this;
#               Kubernetes now does the same)
#
# Each check prints [OK] / [WARN] / [ERROR] and returns 1 ONLY when the tool
# positively REJECTED the credential. "Could not check" is a WARN, never a
# failure. Secrets are passed on stdin, never on a command line, never printed.
###############################################################################

CRED_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CRED_REPO_ROOT="$(cd "${CRED_LIB_DIR}/../.." && pwd)"

# Lines in agent logs that mean New Relic refused the licence key: a 403 or
# "invalid licence" that is about a New Relic endpoint or the licence itself
# (a 401/403 from the Kubernetes API is not a licence problem and is ignored).
# dbplat-nr-403-exact: a 403 only counts as an HTTP status ("HTTP status=403",
# "status code: 403", "403 Forbidden"), never a timestamp (.403) or an inode.
CRED_NR_REJECT_RE='(([Ss]tatus|[Cc]ode|HTTP|[Rr]esponse)[^0-9A-Za-z]{0,3}(code)?[ :=/"]*403([^0-9]|$))|403 Forbidden|[Ii]nvalid (license|licence)|(license|licence) key (is )?invalid'
CRED_NR_ABOUT_RE='newrelic|nr-data|infra-api|metric-api|log-api|insights-collector|collector|licen[cs]e'

cred_admin_value() {   # NAME -> value from the environment, else from ADMIN
    local name="$1" v="${!1:-}"
    if [[ -z "${v}" && -f "${CRED_REPO_ROOT}/shared/secrets/runtime/secrets.env" ]]; then
        v="$(sed -n "s/^${name}=//p" "${CRED_REPO_ROOT}/shared/secrets/runtime/secrets.env" | tail -1 | sed "s/^[\"']//; s/[\"']$//")"
    fi
    printf '%s' "${v}"
}

# cred_nr_judge "<log text>" -> prints offending lines.
#   0 = no rejection
#   1 = New Relic rejected the licence key
#   2 = only region mismatch: an EU key (eu01...) was sent to a US endpoint
#       (*.newrelic.com without .eu.) -- the key is fine, that component is not
cred_nr_judge() {
    local hits key us
    hits="$(printf '%s\n' "$1" | grep -E "${CRED_NR_REJECT_RE}" | grep -iE "${CRED_NR_ABOUT_RE}" | tail -3 || true)"
    [[ -z "${hits}" ]] && return 0
    printf '%s\n' "${hits}" | cut -c1-200 | sed 's/^/        /'
    key="$(cred_admin_value NEW_RELIC_LICENSE_KEY)"
    us="$(printf '%s\n' "${hits}" | grep -E 'newrelic\.com' | grep -vE '\.eu\.|eu01' || true)"
    if [[ "${key}" == eu* && -n "${us}" && "$(printf '%s\n' "${hits}" | grep -c .)" == "$(printf '%s\n' "${us}" | grep -c .)" ]]; then
        return 2
    fi
    return 1
}

cred_nr_report() {   # source-label rc
    case "$2" in
        1) echo "[ERROR] $1: New Relic rejected the licence key (lines above)." ;;
        2) echo "[WARN] $1: an EU licence key is being sent to a US New Relic endpoint (lines above)."
           echo "       The key itself is fine; this component is not set to the EU region, so its data is lost." ;;
    esac
}

check_newrelic_license_k8s() {   # namespace
    local ns="$1" p logs rc bad=0 warn=0
    sleep "${NEWRELIC_KEY_CHECK_DELAY:-15}"   # give fresh agents time to report in
    for p in $(kubectl get pods -n "${ns}" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null || true); do
        logs="$(kubectl logs -n "${ns}" "${p}" --all-containers --since=30m 2>/dev/null || true)"
        rc=0; cred_nr_judge "${logs}" || rc=$?
        cred_nr_report "${p}" "${rc}"
        [[ ${rc} -eq 1 ]] && bad=1
        [[ ${rc} -eq 2 ]] && warn=1
    done
    if [[ ${bad} -eq 1 ]]; then
        echo "[ERROR] The licence key in ADMIN is not accepted by New Relic. Check it is an INGEST - LICENSE key for this account, save it in ADMIN, then DEPLOY New Relic again."
        return 1
    fi
    [[ ${warn} -eq 1 ]] && echo "[WARN] The key is not rejected by New Relic's EU endpoints, but a component uses the US region -- see above."
    echo "[OK] New Relic accepts the licence key"
}

check_newrelic_license_docker() {   # container
    local logs rc=0
    sleep "${NEWRELIC_KEY_CHECK_DELAY:-15}"   # give a fresh agent time to report in
    logs="$(docker logs --since 30m "$1" 2>&1 || true)"
    cred_nr_judge "${logs}" || rc=$?
    cred_nr_report "$1" "${rc}"
    if [[ ${rc} -eq 1 ]]; then
        echo "[ERROR] The licence key in ADMIN is not accepted by New Relic. Check it is an INGEST - LICENSE key for this account, save it in ADMIN, then DEPLOY New Relic again."
        return 1
    fi
    echo "[OK] New Relic accepts the licence key"
}

# Shell run INSIDE the PMM server: token on stdin, prints the HTTP code.
CRED_PMM_PROBE='read -r T
for port in 8443 443; do
  for path in /v1/server/version /v1/version; do
    c=$(curl -sk -o /dev/null -w "%{http_code}" --max-time 10 -H "Authorization: Bearer $T" "https://127.0.0.1:${port}${path}" 2>/dev/null)
    [ "$c" = "000" ] && break
    [ "$c" = "404" ] && continue
    echo "$c"; exit 0
  done
done
echo "000"'

cred_pmm_verdict() {   # http_code
    case "$1" in
        200) echo "[OK] PMM server accepts the token from ADMIN"; return 0 ;;
        401|403) echo "[ERROR] PMM server REJECTED the token from ADMIN (HTTP $1). Create a new service-account token in PMM (Administration -> Users and access -> Service accounts), save it in ADMIN, then register the databases again."; return 1 ;;
        *) echo "[WARN] Could not check the PMM token (PMM answered: ${1:-nothing}) -- not counted as a failure"; return 0 ;;
    esac
}

check_pmm_token_k8s() {   # namespace pod
    local tok code
    tok="$(cred_admin_value PMM_SERVER_TOKEN)"
    [[ -n "${tok}" ]] || { echo "[WARN] No PMM token in ADMIN -- registering databases with PMM will fail until one is saved"; return 0; }
    code="$(printf '%s\n' "${tok}" | kubectl exec -i -n "$1" "$2" -- sh -c "${CRED_PMM_PROBE}" 2>/dev/null | tail -1 || true)"
    cred_pmm_verdict "${code}"
}

check_pmm_token_docker() {   # container
    local tok code
    tok="$(cred_admin_value PMM_SERVER_TOKEN)"
    [[ -n "${tok}" ]] || { echo "[WARN] No PMM token in ADMIN -- registering databases with PMM will fail until one is saved"; return 0; }
    code="$(printf '%s\n' "${tok}" | docker exec -i "$1" sh -c "${CRED_PMM_PROBE}" 2>/dev/null | tail -1 || true)"
    cred_pmm_verdict "${code}"
}

check_splunk_hec_k8s() {   # namespace
    local ns="$1" pod="" s tok="" resp
    pod="$(kubectl get pods -n "${ns}" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null | grep -E 'standalone' | head -1 || true)"
    [[ -n "${pod}" ]] || { echo "[WARN] No Splunk standalone pod found -- HEC test event skipped"; return 0; }
    for s in $(kubectl get secrets -n "${ns}" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null || true); do
        tok="$(kubectl get secret "${s}" -n "${ns}" -o jsonpath='{.data.hec_token}' 2>/dev/null | base64 -d 2>/dev/null || true)"
        [[ -n "${tok}" ]] && break
    done
    [[ -n "${tok}" ]] || { echo "[WARN] No HEC token found in namespace ${ns} -- HEC test event skipped"; return 0; }
    resp="$(printf '%s\n' "${tok}" | kubectl exec -i -n "${ns}" "${pod}" -- sh -c 'read -r T; curl -sk --max-time 15 -H "Authorization: Splunk $T" -H "Content-Type: application/json" -d "{\"event\":{\"source\":\"platform-orchestration\",\"message\":\"HEC validation event\"},\"sourcetype\":\"_json\"}" https://127.0.0.1:8088/services/collector/event' 2>/dev/null || true)"
    case "${resp}" in
        *'"code":0'*|*'"code": 0'*) echo "[OK] Splunk accepted a HEC test event" ;;
        *nvalid*oken*|*'"code":4'*|*'"code": 4'*|*'"code":3'*|*'"code": 3'*|*'"code":2'*|*'"code": 2'*)
            echo "[ERROR] Splunk REJECTED the HEC test event: ${resp:0:160}"; return 1 ;;
        *) echo "[WARN] Could not send a HEC test event (answer: ${resp:0:120}) -- not counted as a failure" ;;
    esac
}
