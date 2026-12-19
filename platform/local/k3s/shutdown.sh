#!/usr/bin/env bash
###############################################################################
# platform/local/k3s/shutdown.sh -- stop local Kubernetes, KEEPING everything
# (cluster state, volumes, databases). Databases are paused first so they stop
# in order (no full-cluster crash). k3s-killall.sh stops the service AND its
# containers (stopping only the service leaves the pods running).
# DESTROY is separate (destroy.sh).
###############################################################################
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
echo; banner "SHUTDOWN LOCAL KUBERNETES (k3s)"; echo
if ! k3s_installed; then echo "[OK] k3s is not installed -- nothing to stop."
elif ! k3s_active && ! pgrep -f containerd-shim >/dev/null 2>&1; then echo "[OK] k3s already stopped."
else
    if k3s_active; then
        if ! KUBE_CONTEXT="${K3S_CONTEXT}" bash "${LIFECYCLE}" pause; then
            echo "[ERROR] Databases did not pause cleanly -- NOT stopping k3s (avoids a cluster crash)."; exit 1
        fi
    fi
    echo "[STOP] k3s service and its containers"
    k3s_sudo /usr/local/bin/k3s-killall.sh >/dev/null
    echo "[OK] k3s stopped (data kept)."
fi
echo; banner "LOCAL KUBERNETES SHUT DOWN"; echo
