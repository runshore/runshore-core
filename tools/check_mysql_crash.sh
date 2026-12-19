#!/usr/bin/env bash

set -euo pipefail

NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
PXC_CLUSTER_NAME="${PXC_CLUSTER_NAME:-pxc-db}"
PXC_PODS=(
    "${PXC_CLUSTER_NAME}-pxc-0"
    "${PXC_CLUSTER_NAME}-pxc-1"
    "${PXC_CLUSTER_NAME}-pxc-2"
)

###############################################################################
# PXC / MySQL crash diagnostic
#
# Read-only diagnostic companion to tools/check_pxc_sync.sh.
#
# It does NOT restart, delete, patch, or modify Kubernetes resources.
#
# Purpose:
#   Distinguish "mysqld is not responding" from evidence that mysqld/container
#   actually crashed, was OOM-killed, entered CrashLoopBackOff, or terminated
#   with an error.
###############################################################################

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

CRASH_FOUND=false

if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1; then
    log "[ERROR] Namespace '${NAMESPACE}' does not exist."
    exit 1
fi

log "Checking PXC/MySQL crash evidence for ${#PXC_PODS[@]} nodes in namespace '${NAMESPACE}'..."
log ""

for pod in "${PXC_PODS[@]}"; do
    log "===== ${pod} ====="

    if ! kubectl get pod "${pod}" -n "${NAMESPACE}" >/dev/null 2>&1; then
        log "[INFO] Pod does not currently exist."
        log ""
        continue
    fi

    kubectl get pod "${pod}" -n "${NAMESPACE}" \
        -o custom-columns='POD:.metadata.name,PHASE:.status.phase,READY:.status.containerStatuses[*].ready,RESTARTS:.status.containerStatuses[*].restartCount' \
        --no-headers 2>/dev/null || true

    log "--- container termination state ---"

    container_json="$(
        kubectl get pod "${pod}" -n "${NAMESPACE}" -o json 2>/dev/null || true
    )"

    if [[ -z "${container_json}" ]]; then
        log "[WARN] Could not retrieve pod JSON."
        log ""
        continue
    fi

    printf '%s\n' "${container_json}" |
        python3 -c '
import json, sys

d = json.load(sys.stdin)

statuses = d.get("status", {}).get("containerStatuses", [])
if not statuses:
    print("[INFO] No container status records found.")
    raise SystemExit(0)

for s in statuses:
    name = s.get("name", "<unknown>")
    restart = s.get("restartCount", 0)
    state = s.get("state", {})
    last = s.get("lastState", {})

    print(f"container={name} restartCount={restart}")

    if "running" in state:
        r = state["running"]
        print(f"  current=RUNNING startedAt={r.get('startedAt', '<unknown>')}")

    elif "waiting" in state:
        w = state["waiting"]
        print(f"  current=WAITING reason={w.get('reason', '<unknown>')} message={w.get('message', '<none>')}")

    elif "terminated" in state:
        t = state["terminated"]
        print(
            f"  current=TERMINATED reason={t.get('reason', '<unknown>')} "
            f"exitCode={t.get('exitCode', '<unknown>')} "
            f"signal={t.get('signal', '<unknown>')} "
            f"startedAt={t.get('startedAt', '<unknown>')} "
            f"finishedAt={t.get('finishedAt', '<unknown>')}"
        )

    if last:
        if "terminated" in last:
            t = last["terminated"]
            print(
                f"  previous=TERMINATED reason={t.get('reason', '<unknown>')} "
                f"exitCode={t.get('exitCode', '<unknown>')} "
                f"signal={t.get('signal', '<unknown>')} "
                f"startedAt={t.get('startedAt', '<unknown>')} "
                f"finishedAt={t.get('finishedAt', '<unknown>')}"
            )
        else:
            print("  previous=" + ",".join(last.keys()))
    else:
        print("  previous=<none>")
'

    log "--- crash indicators ---"

    indicator_output="$(
        printf '%s\n' "${container_json}" |
            python3 -c '
import json, sys

d = json.load(sys.stdin)
found = False

for s in d.get("status", {}).get("containerStatuses", []):
    name = s.get("name", "<unknown>")
    restart = s.get("restartCount", 0)

    states = []
    if s.get("state"):
        states.append(("current", s["state"]))
    if s.get("lastState"):
        states.append(("previous", s["lastState"]))

    for label, state in states:
        t = state.get("terminated")
        w = state.get("waiting")

        if t:
            reason = str(t.get("reason", ""))
            exit_code = t.get("exitCode")
            signal = t.get("signal")

            if reason in {"OOMKilled", "Error", "ContainerCannotRun"} or exit_code not in (0, None) or signal not in (0, None):
                print(
                    f"[CRASH] {name} {label}: reason={reason or "<empty>"} "
                    f"exitCode={exit_code} signal={signal}"
                )
                found = True

        if w:
            reason = str(w.get("reason", ""))
            if reason in {"CrashLoopBackOff", "Error", "RunContainerError", "CreateContainerError"}:
                print(f"[CRASH] {name} {label}: waiting reason={reason}")
                found = True

    if restart > 0:
        print(f"[INFO] {name}: restartCount={restart}")

if not found:
    print("[OK] No Kubernetes container crash signature detected.")
'
    )"

    printf '%s\n' "${indicator_output}"

    if printf '%s\n' "${indicator_output}" | grep -q '^\[CRASH\]'; then
        CRASH_FOUND=true
    fi

    log "--- recent pod events ---"
    kubectl get events -n "${NAMESPACE}" \
        --field-selector "involvedObject.name=${pod}" \
        --sort-by='.lastTimestamp' 2>/dev/null |
        tail -20 || true

    log "--- current container logs (last 120 lines) ---"
    kubectl logs "${pod}" -n "${NAMESPACE}" -c pxc --tail=120 2>&1 || true

    log "--- previous container logs (last 120 lines, if available) ---"
    previous_logs="$(
        kubectl logs "${pod}" -n "${NAMESPACE}" -c pxc --previous --tail=120 2>&1 || true
    )"
    if [[ -n "${previous_logs}" ]]; then
        printf '%s\n' "${previous_logs}"
    else
        log "[INFO] No previous-container logs available."
    fi

    log "--- MySQL/PXC crash/error signatures from current logs ---"
    printf '%s\n' "${previous_logs}" |
        grep -Ei \
            'mysqld.*(abort|crash|fatal|signal|segmentation|core|terminated)|'\
            'innodb.*(fatal|error|crash|corrupt|assert)|'\
            'assertion.*failed|segmentation fault|signal [0-9]+|OOM|out of memory|'\
            'WSREP.*(error|fatal|abort)|'\
            'ERROR [0-9]+|FATAL|Aborting' |
        tail -80 || true

    log ""
done

log "===== NODE SUMMARY ====="

for pod in "${PXC_PODS[@]}"; do
    if kubectl get pod "${pod}" -n "${NAMESPACE}" >/dev/null 2>&1; then
        kubectl get pod "${pod}" -n "${NAMESPACE}" \
            -o custom-columns='POD:.metadata.name,PHASE:.status.phase,READY:.status.containerStatuses[*].ready,RESTARTS:.status.containerStatuses[*].restartCount,REASON:.status.containerStatuses[*].state.waiting.reason' \
            --no-headers 2>/dev/null || true
    else
        log "${pod}: absent"
    fi
done

log ""

if [[ "${CRASH_FOUND}" == "true" ]]; then
    log "[CRASH DETECTED] One or more PXC containers have Kubernetes crash/termination evidence."
    log "Review the container termination state, events, and previous-container logs above."
    exit 2
else
    log "[NO CRASH SIGNATURE] No Kubernetes container crash signature was detected."
    log "A non-responsive mysqld may still require further investigation; this script only reports crash evidence."
    exit 0
fi
