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
# runshore-k3s-context: write this user's kubectl context 'k3s' from /etc/rancher/k3s/k3s.yaml.
# k3s is installed with --write-kubeconfig-mode 0644, so this needs no sudo and works from the UI.
# Same result as the installer's k3s_configure: ~/.kube/k3s.yaml, plus a 'k3s' entry merged into
# ~/.kube/config beside any other contexts (existing config backed up first, never overwritten).
k3s_write_kubeconfig() {
    local src=/etc/rancher/k3s/k3s.yaml kc="${HOME}/.kube/config" k3="${HOME}/.kube/k3s.yaml" ts
    ts="$(date +%Y%m%d_%H%M%S)"
    if [[ ! -r "${src}" ]]; then
        echo "[ERROR] ${src} is not readable by $(id -un), so the 'k3s' context cannot be written." >&2
        echo "        Run once in a terminal: bash scripts/install/install_prereqs_linux.sh --only kubernetes" >&2
        return 1
    fi
    mkdir -p "${HOME}/.kube" && chmod 700 "${HOME}/.kube"
    sed -E 's/^( *(- )?(name|cluster|user|current-context): )default$/\1k3s/' "${src}" > "${k3}"
    chmod 600 "${k3}"
    if [[ -s "${kc}" ]]; then
        cp -p "${kc}" "${kc}.bak.${ts}"
        KUBECONFIG="${kc}" kubectl config delete-context k3s >/dev/null 2>&1 || true
        KUBECONFIG="${kc}" kubectl config delete-cluster k3s >/dev/null 2>&1 || true
        KUBECONFIG="${kc}" kubectl config delete-user k3s >/dev/null 2>&1 || true
        KUBECONFIG="${kc}:${k3}" kubectl config view --flatten > "${kc}.new.${ts}" && mv "${kc}.new.${ts}" "${kc}"
    else
        cp "${k3}" "${kc}"
    fi
    chmod 600 "${kc}"
    [[ -n "$(KUBECONFIG="${kc}" kubectl config current-context 2>/dev/null)" ]] || KUBECONFIG="${kc}" kubectl config use-context k3s >/dev/null
    echo "[OK] kubectl context 'k3s' written to ${kc}"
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
