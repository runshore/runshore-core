#!/usr/bin/env bash
###############################################################################
# scripts/install/install_prereqs_linux.sh -- install everything the platform
# needs on a brand-new Ubuntu 24.04 / 22.04 or Debian 12 machine.
#
#   bash scripts/install/install_prereqs_linux.sh            # everything
#   bash scripts/install/install_prereqs_linux.sh --only required,kubernetes
#
# Groups:  required    Go 1.27, Node.js 24 + npm, Chrome
#          kubernetes  k3s (local Kubernetes, runs directly on Linux -- no Docker, no minikube),
#                      kubectl (context 'k3s'), Helm, storage class 'standard'
#          docker      OPT-IN ONLY (--only docker): Docker Engine + minikube, the previous local setup
#          cloud       Terraform, AWS CLI v2, Azure CLI, Google Cloud CLI (+GKE auth)
#          scripts     python3, jq, git, curl, lsof
#          clients     database clients: psql, mysql, mongosh; Java (for the YCSB workload)
# Anything already installed is skipped. Run as a normal user with sudo.
# Official vendor package sources only. Re-runnable. Log: ~/dbplat-install.log
###############################################################################
set -uo pipefail
GO_VERSION="${GO_VERSION:-1.27.1}"
NODE_VERSION="${NODE_VERSION:-24.11.0}"
MONGOSH_VERSION="${MONGOSH_VERSION:-2.14.1}"   # dbplat-mongosh-pin: npm mongosh 2.14.2 (11 Nov 2026) is missing mongodb-redact and does not start
K3S_CHANNEL="${K3S_CHANNEL:-stable}"   # dbplat-k3s: or pin a release with K3S_VERSION=v1.xx.y+k3s1
K3S_VERSION="${K3S_VERSION:-}"
ONLY="all"
[[ "${1:-}" == "--only" ]] && ONLY="${2:-all}"
LOG="${HOME}/dbplat-install.log"; : > "${LOG}"
# dbplat-manifest: every tool this installer installs is recorded here; uninstall_prereqs_linux.sh
# removes exactly these (never what was already on the machine).
MANIFEST="${XDG_STATE_HOME:-${HOME}/.local/state}/dbplat/installed.list"; mkdir -p "$(dirname "${MANIFEST}")"
# dbplat-k3s: the 'docker' group (Docker Engine + minikube) is opt-in -- never part of "all"
want() {
    if [[ "$1" == docker ]]; then [[ ",${ONLY}," == *",docker,"* ]]; return; fi
    [[ "${ONLY}" == all || ",${ONLY}," == *",$1,"* ]]
}
SUDO=""; [[ "$(id -u)" -ne 0 ]] && SUDO="sudo"
DONE=(); SKIP=(); FAILED=()
row() { printf "  %-2s %-12s %s\n" "$1" "$2" "$3"; }
have() { command -v "$1" >/dev/null 2>&1; }
step() { # name, check-command, install-function
    local name="$1" check="$2" fn="$3"
    if eval "${check}" >/dev/null 2>&1; then row "✓" "${name}" "installed -- skipping"; SKIP+=("${name}"); return; fi
    printf "  .. %-12s installing...\r" "${name}"
    if ( set -e; "${fn}" ) >>"${LOG}" 2>&1 && eval "${check}" >/dev/null 2>&1; then
        row "✓" "${name}" "installed now                 "; DONE+=("${name}")
        grep -qx "${name}" "${MANIFEST}" 2>/dev/null || echo "${name}" >> "${MANIFEST}"
    else
        row "✗" "${name}" "FAILED (see ${LOG})          "; FAILED+=("${name}")
    fi
}

[[ -r /etc/os-release ]] || { echo "[FAIL] not a supported Linux (no /etc/os-release)"; exit 1; }
. /etc/os-release
case "${ID}" in ubuntu|debian) ;; *) echo "[FAIL] ${PRETTY_NAME}: supported are Ubuntu and Debian"; exit 1;; esac
ARCH="$(dpkg --print-architecture)"   # amd64 | arm64
case "${ARCH}" in amd64) GOA=amd64; NA=x64; KA=amd64; AWSA=x86_64;; arm64) GOA=arm64; NA=arm64; KA=arm64; AWSA=aarch64;; *) echo "[FAIL] CPU ${ARCH} not supported"; exit 1;; esac
[[ -n "${SUDO}" ]] && { sudo -n true 2>/dev/null || sudo -v || { echo "[FAIL] this needs sudo"; exit 1; }; }
# dbplat-wsl: Ubuntu under WSL 2 on Windows. The UI is used in the Windows browser (it reaches
# localhost in WSL), so no Linux Chrome; Docker Desktop's WSL integration, when present, is used as is.
IS_WSL=0; { [[ -n "${WSL_DISTRO_NAME:-}" ]] || grep -qi microsoft /proc/version 2>/dev/null; } && IS_WSL=1
DD_WSL=0
if [[ ${IS_WSL} -eq 1 ]] && { [[ -e /mnt/wsl/docker-desktop ]] || readlink -f "$(command -v docker 2>/dev/null)" 2>/dev/null | grep -qE 'docker-desktop|^/mnt/'; }; then DD_WSL=1; fi
echo
echo " INSTALL PREREQUISITES -- ${PRETTY_NAME} (${ARCH})$( [[ ${IS_WSL} -eq 1 ]] && echo "   WSL 2 on Windows")"
echo

apt_ready=0
apt_base() {
    [[ ${apt_ready} -eq 1 ]] && return 0
    ${SUDO} apt-get update -y
    ${SUDO} env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates curl gnupg lsb-release unzip xz-utils git lsof procps psmisc perl build-essential apt-transport-https
    ${SUDO} install -m 0755 -d /etc/apt/keyrings
    apt_ready=1
}
apt_i() { apt_base; ${SUDO} env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@"; }
add_repo() { # name keyurl "deb line"
    apt_base
    curl -fsSL "$2" | ${SUDO} gpg --dearmor --yes -o "/etc/apt/keyrings/$1.gpg"
    echo "$3" | ${SUDO} tee "/etc/apt/sources.list.d/$1.list" >/dev/null
    ${SUDO} apt-get update -y
}

# ---- installers -------------------------------------------------------------
i_scripts() { apt_i python3 python3-venv jq git curl lsof; }   # dbplat-no-ansible: nothing live uses Ansible (24 Nov 2026)
i_docker() {
    add_repo docker "https://download.docker.com/linux/${ID}/gpg" \
        "deb [arch=${ARCH} signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/${ID} ${VERSION_CODENAME} stable"
    apt_i docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    ${SUDO} usermod -aG docker "$(id -un)" || true
}
docker_engine_up() { ${SUDO} docker info >/dev/null 2>&1; }
start_docker_engine() {
    docker_engine_up && return 0
    if [[ -d /run/systemd/system ]]; then
        ${SUDO} systemctl enable --now docker
    else   # no service manager (e.g. a container): start the engine directly
        ${SUDO} sh -c 'nohup dockerd >/var/log/dockerd.log 2>&1 &'
    fi
    for _ in $(seq 1 30); do docker_engine_up && return 0; sleep 2; done
    return 1
}
i_go() {
    apt_base
    curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-${GOA}.tar.gz" -o /tmp/go.tgz
    ${SUDO} rm -rf /usr/local/go && ${SUDO} tar -C /usr/local -xzf /tmp/go.tgz && rm -f /tmp/go.tgz
    echo 'export PATH=/usr/local/go/bin:$PATH' | ${SUDO} tee /etc/profile.d/go.sh >/dev/null
    export PATH=/usr/local/go/bin:${PATH}
}
i_node() {
    apt_base
    curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${NA}.tar.xz" -o /tmp/node.txz
    ${SUDO} tar -C /usr/local --strip-components=1 -xJf /tmp/node.txz && rm -f /tmp/node.txz
}
i_chrome() {
    if [[ "${ARCH}" == amd64 ]]; then
        add_repo google-chrome https://dl.google.com/linux/linux_signing_key.pub \
            "deb [arch=amd64 signed-by=/etc/apt/keyrings/google-chrome.gpg] https://dl.google.com/linux/chrome/deb/ stable main"
        apt_i google-chrome-stable
    elif [[ "${ID}" == debian ]]; then
        apt_i chromium
    else
        echo "Chrome for ARM Ubuntu is only a snap; install Chromium from the Snap Store." >&2; return 1
    fi
}
i_kubectl() {
    apt_base
    local v; v="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
    curl -fsSL "https://dl.k8s.io/release/${v}/bin/linux/${KA}/kubectl" -o /tmp/kubectl
    # dbplat-k3s: never write through a kubectl link to k3s -- remove the link first
    if [[ -L /usr/local/bin/kubectl ]]; then ${SUDO} rm -f /usr/local/bin/kubectl; fi
    ${SUDO} install -m 0755 /tmp/kubectl /usr/local/bin/kubectl && rm -f /tmp/kubectl
}
i_minikube() {
    apt_base
    curl -fsSL "https://storage.googleapis.com/minikube/releases/latest/minikube-linux-${KA}" -o /tmp/minikube
    ${SUDO} install -m 0755 /tmp/minikube /usr/local/bin/minikube && rm -f /tmp/minikube
}
# dbplat-k3s: local Kubernetes for Linux and WSL 2 -- k3s runs directly on the host (systemd service).
# INSTALL_K3S_SYMLINK=skip: no kubectl/crictl/ctr links to k3s -- the standard upstream kubectl is used
# (k3s's built-in kubectl reads ~/.kube/k3s.yaml instead of ~/.kube/config). containerd tools: sudo k3s crictl / ctr.
i_k3s() {
    apt_base
    [[ -d /run/systemd/system ]] || { echo "k3s needs systemd. WSL 2: add [boot] systemd=true to /etc/wsl.conf, then run 'wsl --shutdown' on Windows" >&2; return 1; }
    curl -sfL https://get.k3s.io -o /tmp/k3s-install.sh
    ${SUDO} env INSTALL_K3S_CHANNEL="${K3S_CHANNEL}" ${K3S_VERSION:+INSTALL_K3S_VERSION="${K3S_VERSION}"} \
        INSTALL_K3S_SYMLINK=skip INSTALL_K3S_EXEC="server --disable traefik --write-kubeconfig-mode 0644" sh /tmp/k3s-install.sh
    rm -f /tmp/k3s-install.sh
}
k3s_ready() { ${SUDO} k3s kubectl get --raw=/readyz >/dev/null 2>&1; }
# kubectl context 'k3s' added beside any existing contexts (never overwrites them; backup first),
# plus storage class 'standard' (k3s local-path) so manifests written for minikube keep working.
k3s_configure() {
    local i kc="${HOME}/.kube/config" k3="${HOME}/.kube/k3s.yaml" ts; ts="$(date +%Y%m%d_%H%M%S)"
    for i in $(seq 1 150); do k3s_ready && break; sleep 2; done
    k3s_ready || { echo "k3s API not ready after 5 minutes"; return 1; }
    mkdir -p "${HOME}/.kube" && chmod 700 "${HOME}/.kube"
    ${SUDO} cat /etc/rancher/k3s/k3s.yaml | sed -E 's/^( *(- )?(name|cluster|user|current-context): )default$/\1k3s/' > "${k3}"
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
    export KUBECONFIG="${kc}"   # explicit: the standard kubectl, the merged config
    kubectl config get-contexts k3s
    [[ -n "$(kubectl config current-context 2>/dev/null)" ]] || kubectl config use-context k3s
    kubectl --context k3s get storageclass standard >/dev/null 2>&1 || kubectl --context k3s apply -f - <<'EOF_SC'
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: standard
  labels: {app.kubernetes.io/managed-by: dbplat-installer}
provisioner: rancher.io/local-path
reclaimPolicy: Delete
volumeBindingMode: WaitForFirstConsumer
EOF_SC
    kubectl --context k3s get storageclass standard
}
# the standard upstream kubectl -- not a link to k3s
kubectl_ok() { have kubectl || return 1; [[ "$(readlink -f "$(command -v kubectl)")" != */k3s ]]; }
i_helm() {
    apt_base
    curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | ${SUDO} env HELM_INSTALL_DIR=/usr/local/bin bash
}
i_terraform() {
    local code="${VERSION_CODENAME}"
    add_repo hashicorp https://apt.releases.hashicorp.com/gpg \
        "deb [arch=${ARCH} signed-by=/etc/apt/keyrings/hashicorp.gpg] https://apt.releases.hashicorp.com ${code} main"
    apt_i terraform
}
i_aws() {
    apt_base
    curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-${AWSA}.zip" -o /tmp/awscli.zip
    rm -rf /tmp/aws && unzip -q /tmp/awscli.zip -d /tmp && ${SUDO} /tmp/aws/install --update && rm -rf /tmp/aws /tmp/awscli.zip
}
i_azure() {
    add_repo microsoft https://packages.microsoft.com/keys/microsoft.asc \
        "deb [arch=${ARCH} signed-by=/etc/apt/keyrings/microsoft.gpg] https://packages.microsoft.com/repos/azure-cli/ ${VERSION_CODENAME} main"
    apt_i azure-cli
}
i_gcloud() {
    add_repo google-cloud https://packages.cloud.google.com/apt/doc/apt-key.gpg \
        "deb [signed-by=/etc/apt/keyrings/google-cloud.gpg] https://packages.cloud.google.com/apt cloud-sdk main"
    apt_i google-cloud-cli google-cloud-cli-gke-gcloud-auth-plugin
}
i_psql() { apt_i postgresql-client; }
i_mysql() { if [[ "${ID}" == debian ]]; then apt_i default-mysql-client; else apt_i mysql-client; fi; }
i_mongosh() { ${SUDO} env PATH="/usr/local/bin:${PATH}" npm install -g --no-audit --no-fund "mongosh@${MONGOSH_VERSION}"; }
i_java() { apt_i default-jre-headless; }   # Java runtime for YCSB (MongoDB workload)

export PATH=/usr/local/go/bin:/usr/local/bin:${PATH}
if want scripts;  then echo " Platform scripts";  step python3 "have python3" i_scripts; step jq "have jq" i_scripts; fi
if want required; then echo " Required"
    step Go       "go version | grep -q 'go${GO_VERSION%.*}'" i_go
    # dbplat-go-path: /etc/profile.d/go.sh reaches login shells only; link Go into /usr/local/bin so
    # scripts and non-login shells (wsl -e, cron, services) find it too.
    if [[ -x /usr/local/go/bin/go ]]; then for b in go gofmt; do [[ "$(readlink -f /usr/local/bin/${b} 2>/dev/null)" == /usr/local/go/bin/${b} ]] || ${SUDO} ln -sf /usr/local/go/bin/${b} /usr/local/bin/${b}; done; fi
    step Node.js  "node --version | grep -qE '^v(2[0-9]|[3-9][0-9])\.'" i_node
    if [[ ${IS_WSL} -eq 1 ]]; then row "✓" "Chrome" "not installed in WSL -- use Chrome on Windows (it opens localhost pages in WSL)"; SKIP+=("Chrome")
    else step Chrome   "have google-chrome || have google-chrome-stable || have chromium || have chromium-browser" i_chrome; fi
fi
if want kubernetes; then echo " Kubernetes (k3s)"
    step kubectl "kubectl_ok" i_kubectl
    step k3s "have k3s && ${SUDO} systemctl is-active -q k3s" i_k3s
    if have k3s; then
        if k3s_configure >>"${LOG}" 2>&1; then row "✓" "k3s cluster" "ready -- kubectl context 'k3s', storage class 'standard'"
        else row "✗" "k3s cluster" "not ready (see ${LOG}; sudo journalctl -u k3s)"; FAILED+=("k3s cluster"); fi
    fi
    step Helm "have helm" i_helm
fi
# dbplat-k3s: the previous local setup -- only with: --only docker
if want docker; then echo " Docker + minikube (opt-in)"
    if [[ ${DD_WSL} -eq 1 ]]; then row "✓" "Docker" "Docker Desktop WSL integration -- Docker Engine not installed"; SKIP+=("Docker")
    else step Docker   "have docker"  i_docker; fi
    if have docker && [[ ${DD_WSL} -eq 0 ]]; then
        if start_docker_engine; then row "✓" "Docker engine" "running"; else row "✗" "Docker engine" "not running (see ${LOG} and /var/log/dockerd.log)"; FAILED+=("Docker engine"); fi
    fi
    step minikube "have minikube" i_minikube
fi
if want cloud; then echo " Cloud"; step Terraform "have terraform" i_terraform; step AWS-CLI "have aws" i_aws; step Azure-CLI "have az" i_azure; step gcloud "have gcloud" i_gcloud; fi
if want clients; then echo " Database clients"; step psql "have psql" i_psql; step mysql "have mysql" i_mysql; step mongosh "mongosh --version" i_mongosh; step Java "have java" i_java; fi

echo
echo " installed now: ${#DONE[@]}   already there (skipped): ${#SKIP[@]}   failed: ${#FAILED[@]}"
if id -nG "$(id -un)" 2>/dev/null | grep -qw docker && ! docker info >/dev/null 2>&1; then
    echo " NOTE: you were added to the 'docker' group -- log out and back in (or run: newgrp docker)"
    echo "       so Docker works without sudo. Then: bash scripts/install/check_prereqs.sh"
fi
if [[ ${IS_WSL} -eq 1 ]]; then
    MEMG=$(awk '/MemTotal/{printf "%.1f", $2/1024/1024}' /proc/meminfo)
    echo " WSL: ${MEMG} GiB memory for Linux (set by memory= in %USERPROFILE%\\.wslconfig on Windows)."
fi
[[ ${#FAILED[@]} -eq 0 ]] || { echo " FAILED: ${FAILED[*]} -- details in ${LOG}"; exit 1; }
exit 0
