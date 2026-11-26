#!/usr/bin/env bash
#
# Shut down the local Minikube environment.
#
# Environment responsibility only:
#   - stop the Minikube profile
#
# This preserves the Minikube environment, Kubernetes state, volumes,
# configuration, and workload resources.
#
# DESTROY is deliberately separate and is handled by destroy.sh.
#
set -Eeuo pipefail

PROFILE="${MINIKUBE_PROFILE:-minikube}"

echo
echo "=================================================="
echo " SHUTDOWN MINIKUBE ENVIRONMENT"
echo "=================================================="
echo

if ! command -v minikube >/dev/null 2>&1; then
    echo "[ERROR] minikube is not installed or not in PATH."
    exit 1
fi

STATUS="$(
    minikube status \
        --profile="${PROFILE}" \
        --format='{{.Host}}' \
        2>/dev/null || true
)"

case "${STATUS}" in
    Running)
        echo "[STOP] Minikube profile: ${PROFILE}"
        # Pause databases first so they stop in order (no full-cluster crash).
        if ! KUBE_CONTEXT="${PROFILE}" bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/databases_lifecycle.sh" pause; then
            echo "[ERROR] Databases did not pause cleanly -- NOT stopping Minikube (avoids a cluster crash)."
            exit 1
        fi
        minikube stop --profile="${PROFILE}"
        echo "[OK] Minikube stopped."
        ;;

    Stopped)
        echo "[OK] Minikube profile already stopped: ${PROFILE}"
        ;;

    "")
        echo "[OK] Minikube profile does not exist: ${PROFILE}"
        ;;

    *)
        echo "[INFO] Minikube profile ${PROFILE} is not running."
        echo "[INFO] Current status: ${STATUS}"
        ;;
esac

echo
echo "=================================================="
echo " MINIKUBE ENVIRONMENT SHUT DOWN"
echo "=================================================="
echo
