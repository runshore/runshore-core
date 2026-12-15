#!/usr/bin/env bash
###############################################################################
# platform/lib/workload_timer.sh  (dbplat-workload-timer)
# Every workload stops by itself after a set time, so it never fills the disk
# (MySQL binary logs, PITR uploads, PostgreSQL WAL, MongoDB oplog...).
# Same for MySQL, PostgreSQL, MongoDB and Sybase, Docker and Kubernetes scopes.
#
#   workload_timer.sh arm    <db> [kubernetes]   START: deadline = now + limit,
#                                   small watcher (the folder of the START script)
#   workload_timer.sh disarm <db>   STOP: watcher and deadline removed
#   workload_timer.sh check  <db>   STATUS: one line about the limit; if the
#                                   deadline passed and the watcher is gone (Mac
#                                   restarted...), the workload is stopped now
#   workload_timer.sh watch|fire <db>   internal
# Limit: WORKLOAD_MAX_MINUTES (ADMIN; default 60; 0 = no limit).
# The watcher compares the wall clock every 30 s, so after the Mac sleeps it acts
# at once instead of adding the sleep time. It stops the workload with that
# database's own STOP script, only when STATUS says it is still going.
# Lines printed here never contain the word R-U-N-N-I-N-G: the app treats any
# status output containing it as a working workload.
# dbplat-workload-sampler: START also starts workload_sampler.py (the run's evidence for
# the Workload Report: runtime/evidence/workload/<scope>/<db>/<run>/); STOP and the time
# limit stop it; STATUS restarts it if it died. WORKLOAD_SAMPLER=0 turns it off.
###############################################################################
set -uo pipefail
CMD="${1:-}"; DB="${2:-}"
ROOT="${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
case "${DB}" in mysql|postgres|mongodb|sybase) ;; *) echo "Usage: $0 arm|disarm|check <mysql|postgres|mongodb|sybase>"; exit 2 ;; esac
DIR="${ROOT}/runtime/state/workload"; mkdir -p "${DIR}"
T="${DIR}/${DB}.timer"; P="${DIR}/${DB}.timer.pid"; F="${DIR}/${DB}.finished"; L="${DIR}/${DB}.timer.log"
EVERY="${WORKLOAD_TIMER_EVERY:-30}"

limit_minutes() {
    local v="${WORKLOAD_MAX_MINUTES:-}"
    if [[ -z "${v}" && -f "${ROOT}/shared/secrets/runtime/secrets.env" ]]; then
        v="$(sed -n 's/^WORKLOAD_MAX_MINUTES=//p' "${ROOT}/shared/secrets/runtime/secrets.env" | tail -1 | tr -d "\"' ")"
    fi
    [[ "${v}" =~ ^[0-9]+$ ]] || v=60
    printf '%s' "${v}"
}
scope_now() {
    [[ -n "${SCOPE:-}" ]] && { printf '%s' "${SCOPE}"; return; }
    python3 -c 'import json,sys
try: print(json.load(open(sys.argv[1])).get("provider","unset"))
except Exception: print("unset")' "${ROOT}/runtime/state/scope.json" 2>/dev/null || printf unset
}
script_for() {   # action scope [runtime] -> path of the script the app uses
    local rt="${3:-kubernetes}"   # runshore-containerd-no-docker
    [[ -z "${3:-}" ]] && case "$2" in kubernetes|aws|azure|gcp) rt=kubernetes ;; esac
    if [[ "${DB}" == mysql ]]; then printf '%s' "${ROOT}/db-platform/mysql/workload/$1.sh"
    else printf '%s' "${ROOT}/db-platform/${DB}/workload/${rt}/$1.sh"; fi
}
hhmm() { date -r "$1" +%H:%M 2>/dev/null || date -d "@$1" +%H:%M; }
field() { sed -n "s/^$1=//p" "${T}" 2>/dev/null | tail -1; }
watcher_alive() {
    local pid; pid="$(cat "${P}" 2>/dev/null)"
    [[ "${pid}" =~ ^[0-9]+$ ]] && kill -0 "${pid}" 2>/dev/null &&
        ps -p "${pid}" -o command= 2>/dev/null | grep -q "workload_timer.sh watch ${DB}"
}
start_watcher() {
    nohup bash "${ROOT}/platform/lib/workload_timer.sh" watch "${DB}" >> "${L}" 2>&1 < /dev/null &
    echo $! > "${P}"
}
sampler() {   # start <scope> <run start> | stop <reason>   (dbplat-workload-sampler)
    local py="${ROOT}/platform/lib/workload_sampler.py"
    [[ "${WORKLOAD_SAMPLER:-1}" != 0 && -f "${py}" ]] || return 0
    ROOT_DIR="${ROOT}" python3 "${py}" "$1" "${DB}" "${@:2}" 2>> "${DIR}/${DB}.sampler.log" || true
}
sampler_alive() {
    local pid; pid="$(cat "${DIR}/${DB}.sampler.pid" 2>/dev/null)"
    [[ "${pid}" =~ ^[0-9]+$ ]] && kill -0 "${pid}" 2>/dev/null
}

case "${CMD}" in
arm)
    M="$(limit_minutes)"
    [[ "${M}" == 0 ]] && { rm -f "${T}" "${F}"; echo "[INFO] Workload time limit: none (WORKLOAD_MAX_MINUTES=0)"; sampler start "$(scope_now)" "$(date +%s)"; exit 0; }
    now="$(date +%s)"; dl="$(field deadline)"
    if [[ "${dl}" =~ ^[0-9]+$ ]] && (( dl > now )) && watcher_alive; then
        echo "[INFO] Workload time limit: stops by itself at $(hhmm "${dl}") (set at the first START)"
        sampler start "$(field scope)" "$(field started)"; exit 0
    fi
    sampler stop "new START"
    rm -f "${F}"
    dl=$(( now + ${WORKLOAD_TIMER_SECONDS:-$(( M * 60 ))} ))
    printf 'deadline=%s\nminutes=%s\nscope=%s\nrt=%s\nstarted=%s\n' "${dl}" "${M}" "$(scope_now)" "${3:-}" "${now}" > "${T}"
    watcher_alive && kill "$(cat "${P}")" 2>/dev/null
    start_watcher
    echo "[INFO] Workload time limit: ${M} min -- stops by itself at $(hhmm "${dl}") (ADMIN: WORKLOAD_MAX_MINUTES)"
    sampler start "$(scope_now)" "${now}"
    ;;
disarm)
    sampler stop "${DBPLAT_TIMER_FIRING:+time limit}"
    if [[ -z "${DBPLAT_TIMER_FIRING:-}" ]]; then
        watcher_alive && kill "$(cat "${P}")" 2>/dev/null
        rm -f "${F}"
    fi
    rm -f "${T}" "${P}"
    ;;
watch)
    while :; do
        sleep "${EVERY}" & wait $!
        dl="$(field deadline)"
        [[ "${dl}" =~ ^[0-9]+$ ]] || exit 0                # disarmed
        (( $(date +%s) >= dl )) && exec bash "${ROOT}/platform/lib/workload_timer.sh" fire "${DB}"
    done
    ;;
fire)
    export DBPLAT_TIMER_FIRING=1
    [[ -f "${T}" ]] || exit 0
    M="$(field minutes)"; SC="$(field scope)"; SC="${SC:-$(scope_now)}"; RT="$(field rt)"
    st="$(SCOPE="${SC}" bash "$(script_for status "${SC}" "${RT}")" 2>&1 | tr '[:lower:]' '[:upper:]')"
    if grep -qE 'RUNNING|DEGRADED|STALLED|STARTING' <<< "${st}"; then
        echo "$(date '+%F %T') ${DB}: time limit of ${M} min reached -- stopping the workload"
        SCOPE="${SC}" bash "$(script_for stop "${SC}" "${RT}")" 2>&1 | tail -3
        printf 'minutes=%s\nat=%s\n' "${M}" "$(date +%s)" > "${F}"
    fi
    sampler stop "time limit"
    rm -f "${T}" "${P}"
    ;;
check)
    [[ -n "${DBPLAT_TIMER_FIRING:-}" ]] && exit 0
    now="$(date +%s)"
    if [[ -f "${T}" ]]; then
        dl="$(field deadline)"
        if [[ "${dl}" =~ ^[0-9]+$ ]] && (( dl > now )); then
            watcher_alive || start_watcher                  # e.g. after a Mac restart
            sampler_alive || SAMPLER_QUIET=1 sampler start "$(field scope)" "$(field started)"
            echo "Time limit: stops by itself at $(hhmm "${dl}") (in $(( (dl - now + 59) / 60 )) min)"
        else
            echo "Time limit reached -- stopping the workload now"
            watcher_alive && kill "$(cat "${P}")" 2>/dev/null
            nohup bash "${ROOT}/platform/lib/workload_timer.sh" fire "${DB}" >> "${L}" 2>&1 < /dev/null &
        fi
    elif [[ -f "${F}" ]]; then
        at="$(sed -n 's/^at=//p' "${F}")"; m="$(sed -n 's/^minutes=//p' "${F}")"
        echo "FINISHED: time limit of ${m} min reached at $(hhmm "${at:-${now}}") -- press START for another ${m} min"
    fi
    ;;
*) echo "Usage: $0 arm|disarm|check <db>"; exit 2 ;;
esac
exit 0
