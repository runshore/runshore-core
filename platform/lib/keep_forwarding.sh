#!/usr/bin/env bash
###############################################################################
# platform/lib/keep_forwarding.sh  (dbplat-keep-forwarding, dbplat-forward-health)
# Runs a command (a kubectl port-forward) and starts it again whenever it stops.
# kubectl port-forward exits for good on "lost connection to pod" -- seen live
# when Kubernetes restarted its containers: Splunk web (localhost:18000) stayed
# dead until someone redeployed. Used by the Splunk and PMM web access.
#
# It can also hang without exiting: "error creating error stream ... Timeout
# occurred" and the page never loads (seen 19:34). With KEEP_FORWARDING_CHECK_URL
# set, the URL is tried every KEEP_FORWARDING_CHECK_EVERY seconds (default 20);
# after 2 tries in a row with no answer at all, the port-forward is restarted.
# Any HTTP answer (200, 303, 401, ...) counts as working.
#   KEEP_FORWARDING_CHECK_URL=http://localhost:18000/ \
#     nohup bash keep_forwarding.sh kubectl port-forward -n NS svc/X LOCAL:REMOTE
# Stopping this process (TERM/INT) also stops the port-forward it runs.
###############################################################################
URL="${KEEP_FORWARDING_CHECK_URL:-}"
EVERY="${KEEP_FORWARDING_CHECK_EVERY:-20}"
PID_FILE="${KEEP_FORWARDING_PID_FILE:-}"
child=""

# The supervisor owns only the child it started. On shutdown, stop that child,
# wait for it, and remove only our own PID file (never a replacement's file).
stop() {
    trap - TERM INT
    if [[ -n "${child}" ]] && kill -0 "${child}" 2>/dev/null; then
        kill -TERM "${child}" 2>/dev/null || true
        wait "${child}" 2>/dev/null || true
    fi
    child=""
    if [[ -n "${PID_FILE}" ]]; then
        current="$(cat "${PID_FILE}" 2>/dev/null || true)"
        [[ "${current}" == "$$" ]] && rm -f "${PID_FILE}"
    fi
    exit 0
}
trap stop TERM INT
if [[ -n "${PID_FILE}" ]]; then
    mkdir -p "$(dirname "${PID_FILE}")" || exit 1
    printf '%s\n' "$$" > "${PID_FILE}.tmp.$$" || exit 1
    mv -f "${PID_FILE}.tmp.$$" "${PID_FILE}" || exit 1
fi
trap 'if [[ -n "${PID_FILE}" ]]; then current="$(cat "${PID_FILE}" 2>/dev/null || true)"; [[ "${current}" == "$$" ]] && rm -f "${PID_FILE}"; fi' EXIT
say() { echo "[keep_forwarding] $(date '+%Y-%m-%d %H:%M:%S') $*"; }
if [[ "$#" -eq 0 ]]; then
    echo "[keep_forwarding] ERROR: command to supervise is required" >&2
    exit 2
fi
if ! [[ "$EVERY" =~ ^[1-9][0-9]*$ ]]; then
    echo "[keep_forwarding] ERROR: KEEP_FORWARDING_CHECK_EVERY must be a positive integer" >&2
    exit 2
fi
# dbplat-forward-gone: what is forwarded to (context, namespace, svc/NAME from the args).
# When the namespace or service no longer exists 3 times in a row (the tool was destroyed),
# stop for good instead of retrying every 3 s forever.
KF_CTX=""; KF_NS=""; KF_SVC=""; _p=""
for _a in "$@"; do
    case "${_p}" in --context) KF_CTX="${_a}" ;; -n|--namespace) KF_NS="${_a}" ;; esac
    case "${_a}" in --context=*) KF_CTX="${_a#--context=}" ;; --namespace=*) KF_NS="${_a#--namespace=}" ;; svc/*|service/*) KF_SVC="${_a#*/}" ;; esac
    _p="${_a}"
done
gone=0
target_gone() {
    [[ -n "${KF_SVC}" ]] || return 1
    local out
    out="$(kubectl ${KF_CTX:+--context "${KF_CTX}"} ${KF_NS:+-n "${KF_NS}"} get svc "${KF_SVC}" -o name 2>&1)"
    grep -q 'NotFound' <<< "${out}"
}
answers() {
    local code
    code="$(curl -sk -o /dev/null -m 8 -w '%{http_code}' "${URL}" 2>/dev/null || true)"
    [[ -n "${code}" && "${code}" != "000" ]]
}
while :; do
    "$@" &
    child=$!
    if [[ -n "${URL}" ]]; then
        misses=0
        sleep "${EVERY}" & wait $!
        while kill -0 "${child}" 2>/dev/null; do
            if answers; then
                misses=0
            else
                misses=$((misses + 1))
                if (( misses >= 2 )); then
                    say "port-forward is running but ${URL} does not answer -- restarting it"
                    kill "${child}" 2>/dev/null
                    break
                fi
            fi
            sleep "${EVERY}" & wait $!
        done
    fi
    wait "${child}" 2>/dev/null
    rc=$?
    child=""
    if target_gone; then
        gone=$((gone + 1))
        if (( gone >= 3 )); then
            say "service ${KF_SVC} (namespace ${KF_NS:-default}) no longer exists -- the tool was removed; stopping this web link"
            exit 0
        fi
    else
        gone=0
    fi
    say "port-forward stopped (exit ${rc}) -- starting it again in 3 s"
    sleep 3 & wait $!
done
