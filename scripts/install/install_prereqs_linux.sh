#!/usr/bin/env bash
###############################################################################
# scripts/install/install_prereqs_linux.sh -- install everything the platform
# needs on a brand-new Ubuntu 24.04 / 22.04 or Debian 12 machine.
#
#   bash scripts/install/install_prereqs_linux.sh
#   bash scripts/install/install_prereqs_linux.sh --only cloud
#
# Default customer profile: runtime + local Kubernetes + platform utilities + cloud tools
# (terraform, aws, azure, gcp), so any cloud scope can be selected later without installing anything.
#   required    Go and Node.js + npm (RunShore source runtime)
#   kubernetes  k3s/containerd, kubectl, Helm, storage class 'standard'
#   scripts     python3, jq, git, curl, lsof
#   terraform   Terraform (shared infrastructure-as-code tool for cloud environments)   [default]
#   aws         AWS CLI v2                                                              [default]
#   azure       Azure CLI                                                               [default]
#   gcp         Google Cloud CLI and GKE auth plugin                                    [default]
#   cloud       legacy aggregate profile: all cloud tools
# Optional profiles, installed only when selected:
#   clients     PostgreSQL, MySQL, MongoDB clients/backup tools, Java and crictl
#   podman      Podman, to build the local workload images (MySQL and MongoDB workloads)
# Docker and Minikube are not installed by the customer installer.
# Anything already installed is skipped. Run as a normal user with sudo.
# Official vendor package sources only. Re-runnable. Log: ~/dbplat-install.log
###############################################################################
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=versions.env
source "${SCRIPT_DIR}/versions.env"
GO_VERSION="${GO_VERSION:-${RUNSHORE_GO_VERSION}}"
NODE_VERSION="${NODE_VERSION:-${RUNSHORE_NODE_VERSION}}"
MONGOSH_VERSION="${MONGOSH_VERSION:-${RUNSHORE_MONGOSH_VERSION}}"
HELM_VERSION="${HELM_VERSION:-${RUNSHORE_HELM_VERSION}}"
AWSCLI_KEY_FPR="${AWSCLI_KEY_FPR:-${RUNSHORE_AWSCLI_KEY_FPR}}"
# MongoDB Database Tools are released independently from mongosh / MongoDB Server.
MONGODB_TOOLS_VERSION="${MONGODB_TOOLS_VERSION:-100.20.1}"
MONGODB_TOOLS_KEY_FPR="${MONGODB_TOOLS_KEY_FPR:-${RUNSHORE_MONGODB_TOOLS_KEY_FPR}}"
K3S_CHANNEL="${K3S_CHANNEL:-${RUNSHORE_K3S_CHANNEL}}"
K3S_VERSION="${K3S_VERSION:-}"
ONLY="${RUNSHORE_INSTALL_GROUPS:-required,kubernetes,scripts,terraform,aws,azure,gcp}"
[[ "${1:-}" == "--only" ]] && ONLY="${2:-${ONLY}}"
LOG="${HOME}/dbplat-install.log"; : > "${LOG}"
# dbplat-manifest: every tool this installer installs is recorded here; uninstall_prereqs_linux.sh
# removes exactly these (never what was already on the machine).
MANIFEST="${XDG_STATE_HOME:-${HOME}/.local/state}/dbplat/installed.list"; mkdir -p "$(dirname "${MANIFEST}")"
want() {
    [[ "${ONLY}" == all || ",${ONLY}," == *",$1,"* ]]
}
SUDO=""; [[ "$(id -u)" -ne 0 ]] && SUDO="sudo"
DONE=(); SKIP=(); FAILED=()
row() { printf "  %-2s %-12s %s\n" "$1" "$2" "$3"; }
have() { command -v "$1" >/dev/null 2>&1; }
ADDED_TOGETHER=" "   # runshore-sap-media-v1: tools one install function adds together (see Platform scripts)
step() { # name, check-command, install-function
    local name="$1" check="$2" fn="$3"
    if eval "${check}" >/dev/null 2>&1; then
        if [[ "${ADDED_TOGETHER}" == *" ${name} "* ]]; then   # added a moment ago by an earlier step's install
            row "✓" "${name}" "installed now (with the tools above)"; DONE+=("${name}")
            grep -qx "${name}" "${MANIFEST}" 2>/dev/null || echo "${name}" >> "${MANIFEST}"
        else row "✓" "${name}" "installed -- skipping"; SKIP+=("${name}"); fi
        return
    fi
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
# Require visible, interactive sudo authentication before starting installation.
if [[ -n "${SUDO}" ]]; then
    echo
    echo "[INFO] Administrator privileges are required to install RunShore prerequisites."

    if [[ ! -t 0 || ! -t 2 ]]; then
        echo "[FAIL] No interactive terminal is available for sudo authentication." >&2
        echo "[FAIL] Run this installer directly in an interactive terminal." >&2
        exit 1
    fi

    echo "[INFO] If prompted, enter your Linux user password."
    echo "[INFO] Password characters will not be displayed while typing."
    if ! sudo -v; then
        echo "[FAIL] Administrator authentication failed; installation aborted." >&2
        exit 1
    fi

    echo "[INFO] Administrator authentication successful."
fi
# WSL 2 is still Linux for the shared K3s/containerd installer. Its browser runs on Windows.
IS_WSL=0; { [[ -n "${WSL_DISTRO_NAME:-}" ]] || grep -qi microsoft /proc/version 2>/dev/null; } && IS_WSL=1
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

# ---- verified downloads (B1) -------------------------------------------------
# Every archive is downloaded into a private temp folder (mktemp -d), checked against the SHA-256 the
# vendor publishes, and only then extracted or run. A short or corrupt download stops the step before
# anything is written under /usr/local. Retries cover short network drops.
DL_DIR=""
dl_begin() { DL_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dbplat-dl.XXXXXX")"; }
dl_end() { [[ -n "${DL_DIR}" ]] && rm -rf "${DL_DIR}"; DL_DIR=""; return 0; }
dl_get() { # url dest
    curl -fsSL --retry 3 --retry-delay 2 --retry-all-errors --connect-timeout 20 -o "$2" "$1"
}
dl_verify() { # file expected-sha256
    local got; got="$(sha256sum "$1" | cut -d' ' -f1)"
    if [[ -z "$2" || "${got}" != "$2" ]]; then
        echo "[FAIL] SHA-256 mismatch for $(basename "$1"): expected '$2', got '${got}' -- nothing was installed" >&2
        return 1
    fi
}
dl_hash_in_list() { # list-file name -> prints the hash for that file name; fails if absent
    awk -v n="$2" '$2 == n || $2 == "*" n { print $1; f = 1; exit } END { exit !f }' "$1"
}
dl_hash_only() { # file holding just one hash
    tr -d ' \r\n' < "$1" | grep -E '^[0-9a-f]{64}$'
}

# ---- installers -------------------------------------------------------------
i_scripts() { apt_i python3 python3-venv python3-pip openjdk-25-jdk-headless maven php-cli php-mysql jq git ripgrep curl lsof socat; }   # dbplat-no-ansible: nothing live uses Ansible (24 Nov 2026); socat: runshore-db-relay-v1 (app database relay on k3s)
i_go() {
    apt_base; dl_begin
    local f="go${GO_VERSION}.linux-${GOA}.tar.gz" want
    dl_get "https://dl.google.com/go/${f}.sha256" "${DL_DIR}/sum" && want="$(dl_hash_only "${DL_DIR}/sum")" \
        || { echo "[FAIL] could not get the published SHA-256 for ${f}" >&2; dl_end; return 1; }
    dl_get "https://go.dev/dl/${f}" "${DL_DIR}/${f}" && dl_verify "${DL_DIR}/${f}" "${want}" && gzip -t "${DL_DIR}/${f}" \
        || { dl_end; return 1; }
    ${SUDO} rm -rf /usr/local/go && ${SUDO} tar -C /usr/local -xzf "${DL_DIR}/${f}" || { dl_end; return 1; }
    dl_end
    echo 'export PATH=/usr/local/go/bin:$PATH' | ${SUDO} tee /etc/profile.d/go.sh >/dev/null
    export PATH=/usr/local/go/bin:${PATH}
}
i_node() {
    apt_base; dl_begin
    local f="node-v${NODE_VERSION}-linux-${NA}.tar.xz" base="https://nodejs.org/dist/v${NODE_VERSION}" want
    dl_get "${base}/SHASUMS256.txt" "${DL_DIR}/SHASUMS256.txt" && want="$(dl_hash_in_list "${DL_DIR}/SHASUMS256.txt" "${f}")" \
        || { echo "[FAIL] could not get the published SHA-256 for ${f}" >&2; dl_end; return 1; }
    dl_get "${base}/${f}" "${DL_DIR}/${f}" && dl_verify "${DL_DIR}/${f}" "${want}" && xz -t "${DL_DIR}/${f}" \
        || { dl_end; return 1; }
    ${SUDO} tar -C /usr/local --strip-components=1 -xJf "${DL_DIR}/${f}"; local rc=$?
    dl_end; return ${rc}
}
i_kubectl() {
    apt_base; dl_begin
    local v want; v="${KUBECTL_VERSION:-}"
    if [[ -z "${v}" ]]; then dl_get https://dl.k8s.io/release/stable.txt "${DL_DIR}/stable" && v="$(tr -d ' \r\n' < "${DL_DIR}/stable")"; fi
    [[ "${v}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "[FAIL] unexpected kubectl version '${v}'" >&2; dl_end; return 1; }
    dl_get "https://dl.k8s.io/release/${v}/bin/linux/${KA}/kubectl.sha256" "${DL_DIR}/sum" && want="$(dl_hash_only "${DL_DIR}/sum")" \
        || { echo "[FAIL] could not get the published SHA-256 for kubectl ${v}" >&2; dl_end; return 1; }
    dl_get "https://dl.k8s.io/release/${v}/bin/linux/${KA}/kubectl" "${DL_DIR}/kubectl" && dl_verify "${DL_DIR}/kubectl" "${want}" \
        || { dl_end; return 1; }
    # dbplat-k3s: never write through a kubectl link to k3s -- remove the link first
    if [[ -L /usr/local/bin/kubectl ]]; then ${SUDO} rm -f /usr/local/bin/kubectl; fi
    ${SUDO} install -m 0755 "${DL_DIR}/kubectl" /usr/local/bin/kubectl; local rc=$?
    dl_end; return ${rc}
}
# Local Kubernetes on native Linux, WSL 2 and the macOS Lima guest: K3s runs under systemd.
# INSTALL_K3S_SYMLINK=skip: no kubectl/crictl/ctr links to k3s -- the standard upstream kubectl is used
# (k3s's built-in kubectl reads ~/.kube/k3s.yaml instead of ~/.kube/config). containerd tools: sudo k3s crictl / ctr.
i_k3s() {
    apt_base
    [[ -d /run/systemd/system ]] || { echo "k3s needs systemd. WSL 2: add [boot] systemd=true to /etc/wsl.conf, then run 'wsl --shutdown' on Windows" >&2; return 1; }
    # The k3s install script is fetched into a private folder and checked to be a shell script before it runs;
    # that script then verifies the k3s binary against the SHA-256 list published with the release.
    dl_begin
    dl_get https://get.k3s.io "${DL_DIR}/k3s-install.sh" && head -c 2 "${DL_DIR}/k3s-install.sh" | grep -q '#!' && sh -n "${DL_DIR}/k3s-install.sh" \
        || { echo "[FAIL] the k3s install script did not download correctly -- nothing was installed" >&2; dl_end; return 1; }
    ${SUDO} env INSTALL_K3S_CHANNEL="${K3S_CHANNEL}" ${K3S_VERSION:+INSTALL_K3S_VERSION="${K3S_VERSION}"} \
        INSTALL_K3S_SYMLINK=skip INSTALL_K3S_EXEC="server --disable traefik --write-kubeconfig-mode 0644" sh "${DL_DIR}/k3s-install.sh"
    local rc=$?; dl_end; return ${rc}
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
# Pinned Helm release (RUNSHORE_HELM_VERSION in versions.env), checked against the SHA-256 Helm publishes
# before anything is installed. Replaces piping the get-helm-3 script from the moving main branch into bash.
i_helm() {
    apt_base; dl_begin
    local v="${HELM_VERSION}" f want
    [[ "${v}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "[FAIL] unexpected Helm version '${v}'" >&2; dl_end; return 1; }
    f="helm-v${v}-linux-${GOA}.tar.gz"
    dl_get "https://get.helm.sh/${f}.sha256sum" "${DL_DIR}/sum" \
        && want="$(dl_hash_in_list "${DL_DIR}/sum" "${f}" 2>/dev/null || dl_hash_only "${DL_DIR}/sum")" && [[ -n "${want}" ]] \
        || { echo "[FAIL] could not get the published SHA-256 for ${f}" >&2; dl_end; return 1; }
    dl_get "https://get.helm.sh/${f}" "${DL_DIR}/${f}" && dl_verify "${DL_DIR}/${f}" "${want}" && gzip -t "${DL_DIR}/${f}" \
        || { dl_end; return 1; }
    tar -xzf "${DL_DIR}/${f}" -C "${DL_DIR}" "linux-${GOA}/helm" || { dl_end; return 1; }
    ${SUDO} install -m 0755 "${DL_DIR}/linux-${GOA}/helm" /usr/local/bin/helm; local rc=$?
    dl_end; return ${rc}
}
i_terraform() {
    local code="${VERSION_CODENAME}"
    add_repo hashicorp https://apt.releases.hashicorp.com/gpg \
        "deb [arch=${ARCH} signed-by=/etc/apt/keyrings/hashicorp.gpg] https://apt.releases.hashicorp.com ${code} main"
    apt_i terraform
}
i_aws() {
    # SEC-008: private temp folder (not a fixed /tmp path), and the download must be signed by the AWS CLI team
    # key. The key is kept in the repo (scripts/install/keys/) and its fingerprint is pinned in versions.env, so
    # a swapped key or a swapped download both stop the step before anything is installed. When AWS rotates the
    # key, update the .asc file and RUNSHORE_AWSCLI_KEY_FPR together.
    apt_base; dl_begin
    local base="${AWSCLI_BASE_URL:-https://awscli.amazonaws.com}" f="awscli-exe-linux-${AWSA}.zip"
    local key="${AWSCLI_KEY_FILE:-${SCRIPT_DIR}/keys/awscli-team-public-key.asc}"
    [[ -f "${key}" ]] || { echo "[FAIL] AWS CLI signing key file is missing: ${key}" >&2; dl_end; return 1; }
    [[ "${AWSCLI_KEY_FPR}" =~ ^[0-9A-F]{40}$ ]] || { echo "[FAIL] the AWS CLI key fingerprint pin is not set" >&2; dl_end; return 1; }
    export GNUPGHOME="${DL_DIR}/gnupg"; mkdir -m 700 "${GNUPGHOME}"
    gpg --batch --quiet --import "${key}" >/dev/null 2>&1 \
        || { echo "[FAIL] could not read the AWS CLI signing key" >&2; unset GNUPGHOME; dl_end; return 1; }
    local got; got="$(gpg --batch --with-colons --fingerprint 2>/dev/null | awk -F: '$1=="fpr"{print $10; exit}')" || true
    [[ "${got}" == "${AWSCLI_KEY_FPR}" ]] \
        || { echo "[FAIL] the AWS CLI signing key is ${got:-unreadable}, expected ${AWSCLI_KEY_FPR} -- nothing was installed" >&2; unset GNUPGHOME; dl_end; return 1; }
    dl_get "${base}/${f}" "${DL_DIR}/${f}" && dl_get "${base}/${f}.sig" "${DL_DIR}/${f}.sig" \
        || { echo "[FAIL] could not download the AWS CLI package and its signature -- nothing was installed" >&2; unset GNUPGHOME; dl_end; return 1; }
    local st; st="$(gpg --batch --status-fd 1 --verify "${DL_DIR}/${f}.sig" "${DL_DIR}/${f}" 2>/dev/null)" || true
    if ! printf '%s\n' "${st}" | grep -q '^\[GNUPG:\] GOODSIG ' \
       || ! printf '%s\n' "${st}" | awk -v fp="${AWSCLI_KEY_FPR}" '$2 == "VALIDSIG" && $NF == fp { ok = 1 } END { exit !ok }'; then
        echo "[FAIL] the AWS CLI package is not signed by the AWS CLI team key -- nothing was installed" >&2
        unset GNUPGHOME; dl_end; return 1
    fi
    unzip -q "${DL_DIR}/${f}" -d "${DL_DIR}/x" && ${SUDO} "${DL_DIR}/x/aws/install" --update; local rc=$?
    unset GNUPGHOME; dl_end; return ${rc}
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
i_mongodb_tools() {
    # SEC-016: private temp folder (not a fixed /tmp path), and the .deb must be signed by the MongoDB Database Tools
    # signing key. The key is kept in the repo (scripts/install/keys/) and its fingerprint is pinned in versions.env.
    # When MongoDB rotates the key, update the .asc file and RUNSHORE_MONGODB_TOOLS_KEY_FPR together.
    apt_base
    local platform tool_arch package
    case "${ID}:${VERSION_ID}:${ARCH}" in
        ubuntu:24.04:amd64) platform=ubuntu2404; tool_arch=x86_64 ;;
        ubuntu:24.04:arm64) platform=ubuntu2404; tool_arch=arm64 ;;
        ubuntu:22.04:amd64) platform=ubuntu2204; tool_arch=x86_64 ;;
        ubuntu:22.04:arm64) platform=ubuntu2204; tool_arch=arm64 ;;
        debian:12:amd64) platform=debian12; tool_arch=x86_64 ;;
        *)
            echo "MongoDB Database Tools ${MONGODB_TOOLS_VERSION} has no configured official package for ${PRETTY_NAME} (${ARCH})" >&2
            return 1
            ;;
    esac
    package="mongodb-database-tools-${platform}-${tool_arch}-${MONGODB_TOOLS_VERSION}.deb"
    dl_begin
    local base="${MONGODB_TOOLS_BASE_URL:-https://fastdl.mongodb.org/tools/db}"
    local key="${MONGODB_TOOLS_KEY_FILE:-${SCRIPT_DIR}/keys/mongodb-tools-signing-key.asc}"
    [[ -f "${key}" ]] || { echo "[FAIL] MongoDB tools signing key file is missing: ${key}" >&2; dl_end; return 1; }
    [[ "${MONGODB_TOOLS_KEY_FPR}" =~ ^[0-9A-F]{40}$ ]] || { echo "[FAIL] the MongoDB tools key fingerprint pin is not set" >&2; dl_end; return 1; }
    export GNUPGHOME="${DL_DIR}/gnupg"; mkdir -m 700 "${GNUPGHOME}"
    gpg --batch --quiet --import "${key}" >/dev/null 2>&1 \
        || { echo "[FAIL] could not read the MongoDB tools signing key" >&2; unset GNUPGHOME; dl_end; return 1; }
    local got; got="$(gpg --batch --with-colons --fingerprint 2>/dev/null | awk -F: '$1=="fpr"{print $10; exit}')" || true
    [[ "${got}" == "${MONGODB_TOOLS_KEY_FPR}" ]] \
        || { echo "[FAIL] the MongoDB tools signing key is ${got:-unreadable}, expected ${MONGODB_TOOLS_KEY_FPR} -- nothing was installed" >&2; unset GNUPGHOME; dl_end; return 1; }
    dl_get "${base}/${package}" "${DL_DIR}/${package}" && dl_get "${base}/${package}.sig" "${DL_DIR}/${package}.sig" \
        || { echo "[FAIL] could not download the MongoDB tools package and its signature -- nothing was installed" >&2; unset GNUPGHOME; dl_end; return 1; }
    local st; st="$(gpg --batch --status-fd 1 --verify "${DL_DIR}/${package}.sig" "${DL_DIR}/${package}" 2>/dev/null)" || true
    if ! printf '%s\n' "${st}" | grep -q '^\[GNUPG:\] GOODSIG ' \
       || ! printf '%s\n' "${st}" | awk -v fp="${MONGODB_TOOLS_KEY_FPR}" '$2 == "VALIDSIG" && $NF == fp { ok = 1 } END { exit !ok }'; then
        echo "[FAIL] the MongoDB tools package is not signed by the MongoDB tools key -- nothing was installed" >&2
        unset GNUPGHOME; dl_end; return 1
    fi
    ${SUDO} env DEBIAN_FRONTEND=noninteractive apt install -y "${DL_DIR}/${package}"; local rc=$?
    unset GNUPGHOME; dl_end; return ${rc}
}
i_java() { apt_i default-jre-headless; }   # Java runtime for YCSB (MongoDB workload)

# Podman builds the local workload images (db-platform/*/workload/kubernetes/build.sh) where
# there is no Docker -- the containerd edition on Linux, WSL 2 and the macOS Lima VM.
i_podman() { apt_i podman; }

# K3s is installed with upstream symlinks disabled. Provide the familiar crictl
# command as a small, explicitly marked wrapper, without replacing an existing tool.
i_crictl() {
    local k3s_bin
    k3s_bin="$(command -v k3s)" || return 1
    if [[ -e /usr/local/bin/crictl || -L /usr/local/bin/crictl ]]; then
        echo "Refusing to replace existing /usr/local/bin/crictl" >&2
        return 1
    fi
    ${SUDO} install -d -m 0755 /usr/local/bin
    printf '#!/bin/sh\n# runshore-managed-crictl-wrapper\nexec "%s" crictl "$@"\n' "${k3s_bin}" | ${SUDO} tee /usr/local/bin/crictl >/dev/null
    ${SUDO} chmod 0755 /usr/local/bin/crictl
}

export PATH=/usr/local/go/bin:/usr/local/bin:${PATH}
# runshore-scripts-steps-v1: one check per tool. The old single "have python3" check skipped every
# package below on a stock Ubuntu (python3 is always there), so a fresh VM lacked venv, pip, Java 25,
# maven, php, php-mysql and socat. i_scripts installs them all in one apt call; each check decides.
java25_ok() { local v; v="$(java -version 2>&1 | sed -nE 's/.*version "([0-9]+)[^"]*".*/\1/p' | head -n 1)"; [[ "${v}" =~ ^[0-9]+$ && "${v}" -ge 25 ]]; }
SCRIPT_TOOLS="python3|have python3
ripgrep|have rg
python3-venv|python3 -c 'import ensurepip, venv'
pip3|have pip3
Java-25|java25_ok
maven|have mvn
php|have php
php-mysql|php -m 2>/dev/null | grep -qi mysqli
socat|have socat
jq|have jq
ripgrep|have rg"
if want scripts;  then echo " Platform scripts"
    # i_scripts installs them all in one apt call: note which are missing now, so each one it adds is
    # shown and recorded (uninstall_prereqs_linux.sh removes exactly what is recorded).
    while IFS='|' read -r n c; do eval "${c}" >/dev/null 2>&1 || ADDED_TOGETHER+="${n} "; done <<<"${SCRIPT_TOOLS}"
    while IFS='|' read -r n c; do step "${n}" "${c}" i_scripts; done <<<"${SCRIPT_TOOLS}"
    ADDED_TOGETHER=" "
fi
if want required; then echo " Required"
    step Go       "go version | grep -q 'go${GO_VERSION%.*}'" i_go
    # dbplat-go-path: /etc/profile.d/go.sh reaches login shells only; link Go into /usr/local/bin so
    # scripts and non-login shells (wsl -e, cron, services) find it too.
    if [[ -x /usr/local/go/bin/go ]]; then for b in go gofmt; do [[ "$(readlink -f /usr/local/bin/${b} 2>/dev/null)" == /usr/local/go/bin/${b} ]] || ${SUDO} ln -sf /usr/local/go/bin/${b} /usr/local/bin/${b}; done; fi
    step Node.js  "node --version | grep -qE '^v(2[0-9]|[3-9][0-9])\.'" i_node
    row "✓" "Browser" "use the browser on this machine (not installed inside the Linux host)"
fi
if want kubernetes; then echo " Kubernetes (K3s + containerd)"
    step kubectl "kubectl_ok" i_kubectl
    step k3s "have k3s && ${SUDO} systemctl is-active -q k3s" i_k3s
    if have k3s; then
        if k3s_configure >>"${LOG}" 2>&1; then row "✓" "k3s cluster" "ready -- kubectl context 'k3s', storage class 'standard'"
        else row "✗" "k3s cluster" "not ready (see ${LOG}; sudo journalctl -u k3s)"; FAILED+=("k3s cluster"); fi
    fi
    step Helm "have helm" i_helm
fi
if want cloud || want terraform; then echo " Terraform"; step Terraform "have terraform" i_terraform; fi
if want cloud || want aws; then echo " AWS tools"; step AWS-CLI "have aws" i_aws; fi
if want cloud || want azure; then echo " Azure tools"; step Azure-CLI "have az" i_azure; fi
if want cloud || want gcp; then echo " GCP tools"; step gcloud "have gcloud" i_gcloud; fi
if want clients; then
    echo " Database clients and backup tools"
    step psql "have psql && have pg_dump && have pg_restore" i_psql
    step mysql "have mysql && have mysqldump" i_mysql
    step mongosh "mongosh --version" i_mongosh
    step MongoDBTools "have mongodump && have mongorestore" i_mongodb_tools
    step Java "have java" i_java
    step crictl "have crictl" i_crictl
fi
if want podman; then echo " Workload image build"; step Podman "have podman" i_podman; fi

echo
echo " installed now: ${#DONE[@]}   already there (skipped): ${#SKIP[@]}   failed: ${#FAILED[@]}"
if [[ ${IS_WSL} -eq 1 ]]; then
    MEMG=$(awk '/MemTotal/{printf "%.1f", $2/1024/1024}' /proc/meminfo)
    echo " WSL: ${MEMG} GiB memory for Linux (set by memory= in %USERPROFILE%\\.wslconfig on Windows)."
fi
[[ ${#FAILED[@]} -eq 0 ]] || { echo " FAILED: ${FAILED[*]} -- details in ${LOG}"; exit 1; }
exit 0
