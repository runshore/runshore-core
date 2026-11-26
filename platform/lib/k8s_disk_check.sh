#!/usr/bin/env bash
###############################################################################
# platform/lib/k8s_disk_check.sh  (dbplat-disk-check)
# Free disk space on every Kubernetes node, from the kubelet's own summary
# (/api/v1/nodes/<node>/proxy/stats/summary) -- the same on minikube, EKS,
# AKS and GKE. Seen live: at 100% PXC froze every write and later crashed.
#   ERROR (return 1): < 2 GB or < 3% free
#   WARN            : < 10 GB or < 10% free
# "Could not check" is a WARN, never a failure.
###############################################################################
dbplat_check_node_disk() {
    local ctx=() nodes n raw avail cap pct gb rc=0
    [[ -n "${KUBE_CONTEXT:-}" ]] && ctx=(--context "${KUBE_CONTEXT}")
    nodes="$(kubectl ${ctx[@]+"${ctx[@]}"} get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null || true)"
    if [[ -z "${nodes}" ]]; then
        echo "[WARN] Could not check node disk space (cluster not reachable)"
        return 0
    fi
    for n in ${nodes}; do
        raw="$(kubectl ${ctx[@]+"${ctx[@]}"} get --raw "/api/v1/nodes/${n}/proxy/stats/summary" 2>/dev/null || true)"
        read -r avail cap <<< "$(printf '%s' "${raw}" | python3 -c '
import json, sys
try:
    fs = json.load(sys.stdin)["node"]["fs"]
    print(int(fs["availableBytes"]), int(fs["capacityBytes"]))
except Exception:
    print("x x")')"
        if ! [[ "${avail}" =~ ^[0-9]+$ && "${cap}" =~ ^[0-9]+$ && "${cap}" -gt 0 ]]; then
            echo "[WARN] Could not read disk space of node ${n}"
            continue
        fi
        pct=$(( avail * 100 / cap )); gb=$(( avail / 1073741824 ))
        if (( gb < 2 || pct < 3 )); then
            echo "[ERROR] Node ${n} disk almost full: ${gb} GB free (${pct}%). Databases freeze when it fills."
            echo "        Free space first: local -- unused Docker images/volumes (free_docker_volumes.sh); cloud -- a bigger node disk."
            rc=1
        elif (( gb < 10 || pct < 10 )); then
            echo "[WARN] Node ${n} disk getting full: ${gb} GB free (${pct}%)"
        else
            echo "[PASS] Node ${n} disk: ${gb} GB free (${pct}%)"
        fi
    done
    return ${rc}
}
