#!/usr/bin/env bash
###############################################################################
# platform/lib/local_cluster.sh -- helpers for the LOCAL Kubernetes scope.
#   K3s (its own containerd, no Docker) runs on native Linux, WSL 2 and inside
#   the Ubuntu Lima guest on macOS. The Minikube branch is retained for legacy
#   test/development contexts; the customer installer no longer installs it.
# Source it:  source "${ROOT_DIR}/platform/lib/local_cluster.sh"
#
#   local_cluster_kind              -> prints "k3s" for the supported customer runtime
#   local_images_prepare IMAGE...   -> makes each image available in the local cluster:
#        k3s     : sudo k3s crictl pull (into k3s's containerd); without password-less sudo
#                  the pod pulls it on start (imagePullPolicy IfNotPresent)
#        minikube: retained for legacy test/development contexts only.
#      returns 1 (and says which image) when an image cannot be found.
# DBPLAT_OS overrides the detected OS; DBPLAT_TEST_NOT_ROOT=1 acts as a normal user (tests only).
###############################################################################
local_cluster_kind() {
    local ctx="${KUBE_CONTEXT:-$(kubectl config current-context 2>/dev/null || true)}"
    case "${ctx}" in
        k3s*)      echo k3s ;;
        minikube*) echo minikube ;;
        *) if [[ "${DBPLAT_OS:-$(uname -s)}" == Linux ]]; then echo k3s; else echo minikube; fi ;;
    esac
}

_lc_root() { [[ "${DBPLAT_TEST_NOT_ROOT:-0}" != 1 && "$(id -u)" -eq 0 ]]; }

local_images_prepare() {
    local kind img
    kind="$(local_cluster_kind)"
    for img in "$@"; do
        case "${kind}" in
            minikube)
                if ! docker image inspect "${img}" >/dev/null 2>&1 && ! docker pull -q "${img}" >/dev/null; then
                    echo "[ERROR] image not found: ${img}"; return 1
                fi
                minikube image load "${img}" || { echo "[ERROR] could not load ${img} into minikube"; return 1; }
                echo "[OK] ${img} loaded into minikube"
                ;;
            k3s)
                if _lc_root || sudo -n true 2>/dev/null; then
                    local SUDO=""; _lc_root || SUDO="sudo -n"
                    ${SUDO} k3s crictl pull "${img}" >/dev/null || { echo "[ERROR] image not found: ${img}"; return 1; }
                    echo "[OK] ${img} pulled into k3s (containerd)"
                else
                    echo "[INFO] ${img}: k3s pulls it when the pod starts (no password-less sudo to pre-pull)"
                fi
                ;;
        esac
    done
}
