#!/usr/bin/env bash
# tools/docker/stop.sh
#
# Stops Docker Desktop independently of the rest of the stack. Frees
# significant memory -- Docker Desktop's own VM (via macOS's
# Virtualization.framework) commonly holds several GB resident even
# when mostly idle. Confirmed this session: a single
# com.apple.Virtualization process backing Docker Desktop was using
# ~6.9GB alone.
#
# Stops minikube FIRST, deliberately: minikube here runs on the
# `docker` driver, meaning its containers live INSIDE Docker Desktop's
# own VM rather than a separate one. Quitting Docker out from under a
# running minikube risks leaving its state inconsistent for next
# start. `minikube stop` alone won't free the memory this script is
# for (the VM stays up, shared with Docker Desktop generally) -- the
# real win is quitting Docker Desktop itself, which this does after.
#
# Safe to run any time real work is on a cloud scope (aws/azure/gcp)
# -- those talk directly to the cloud provider's API, no dependency
# on Docker/minikube at all.
#
# Written to be callable independently, or eventually invoked as one
# step of a broader "free local resources" reset action (see
# manage-stack.sh's ensure_docker_running/check_cluster_backends for
# the mirror-image start-side logic already in place there).

set -euo pipefail

echo "=== Stopping Docker Desktop ==="
echo

if command -v minikube >/dev/null 2>&1; then
    minikube_status="$(minikube status --format '{{.Host}}' 2>/dev/null || echo "NotFound")"

    if [[ "${minikube_status}" == "Running" ]]; then
        echo "[STOP] minikube (currently running on the docker driver)..."
        minikube stop
    else
        echo "[OK] minikube not running (${minikube_status})"
    fi
else
    echo "[SKIP] minikube not installed"
fi

echo
if ! docker info >/dev/null 2>&1; then
    echo "[OK] Docker Desktop already stopped"
else
    echo "[STOP] Quitting Docker Desktop..."
    osascript -e 'quit app "Docker"'

    echo "[INFO] Waiting for Docker Desktop to fully shut down..."
    waited=0
    timeout=60
    while docker info >/dev/null 2>&1; do
        sleep 2
        waited=$((waited + 2))
        if [[ "${waited}" -ge "${timeout}" ]]; then
            echo "[WARN] Docker Desktop did not report stopped within ${timeout}s -- it may still be shutting down in the background."
            break
        fi
    done

    if ! docker info >/dev/null 2>&1; then
        echo "[OK] Docker Desktop stopped (took ${waited}s)"
    fi
fi

echo
echo "Done. Check memory freed with: top -l 1 -o mem | head -10"
