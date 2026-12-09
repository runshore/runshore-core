#!/usr/bin/env bash
###############################################################################
# platform/local/k3s/common.sh -- shared by the k3s environment actions.
# Local Kubernetes on Linux / WSL 2 / macOS Lima guest = k3s (containerd), installed by
# scripts/install/install_prereqs_linux.sh (kubectl context "k3s",
# storage class "standard"). macOS runs this code inside its Ubuntu Lima guest.
###############################################################################
K3S_CONTEXT="${KUBE_CONTEXT:-k3s}"
K3S_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
LIFECYCLE="${K3S_ROOT}/platform/local/minikube/databases_lifecycle.sh"   # generic: works on any context

# sudo without a password prompt: the platform runs these from the UI (no terminal).
k3s_sudo() {
    if [[ "$(id -u)" -eq 0 ]]; then "$@"; return; fi
    if ! sudo -n true 2>/dev/null; then
        echo "[ERROR] this action needs sudo without a password prompt for: $*" >&2
        echo "        Run it once in a terminal (sudo will ask), or allow it in sudoers." >&2
        return 1
    fi
    sudo -n "$@"
}
k3s_installed() { command -v k3s >/dev/null 2>&1 && [[ -x /usr/local/bin/k3s ]]; }
k3s_active()    { systemctl is-active -q k3s 2>/dev/null; }
k() { kubectl --context "${K3S_CONTEXT}" --request-timeout=20s "$@"; }
banner() { echo "=================================================="; echo " $*"; echo "=================================================="; }
wait_node_ready() { # seconds
    local i
    for i in $(seq 1 $(( ${1:-300} / 5 ))); do
        k wait --for=condition=Ready node --all --timeout=5s >/dev/null 2>&1 && return 0
        sleep 5
    done
    return 1
}
