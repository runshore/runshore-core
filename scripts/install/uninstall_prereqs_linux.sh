#!/usr/bin/env bash
###############################################################################
# scripts/install/uninstall_prereqs_linux.sh -- the counterpart of install_prereqs_linux.sh:
# removes the tools that installer installed on this machine, and nothing else.
#
#   bash scripts/install/uninstall_prereqs_linux.sh          shows the plan, asks once, removes
#   bash scripts/install/uninstall_prereqs_linux.sh --yes    no question (for scripted teardowns)
#
# What it removes comes from the installer's record ~/.local/state/dbplat/installed.list
# (one tool per line). Tools that were on the machine before the installer ran are never
# touched, and the operating system's own python3, git and curl are never removed.
# Order: the minikube cluster and its Docker data go first, then the tools, then the
# package sources and keys the installer added, then apt autoremove.
# WARNING: removing Docker deletes all its images, containers and volumes (/var/lib/docker).
# Safe to run twice. Log: ~/dbplat-uninstall.log
###############################################################################
set -uo pipefail
YES=0; [[ "${1:-}" == "--yes" ]] && YES=1
MANIFEST="${XDG_STATE_HOME:-${HOME}/.local/state}/dbplat/installed.list"
LOG="${HOME}/dbplat-uninstall.log"; : > "${LOG}"
SUDO=""; [[ "$(id -u)" -ne 0 ]] && SUDO="sudo"
ME="$(id -un)"
row() { printf "  %-2s %-12s %s\n" "$1" "$2" "$3"; }
have() { command -v "$1" >/dev/null 2>&1; }
x() { echo "    + $*" >> "${LOG}"; "$@" >> "${LOG}" 2>&1; }
apt_purge() { local p=(); for k in "$@"; do dpkg -s "$k" >/dev/null 2>&1 && p+=("$k"); done; [[ ${#p[@]} -eq 0 ]] || x ${SUDO} env DEBIAN_FRONTEND=noninteractive apt-get purge -y "${p[@]}"; }
rm_list() { x ${SUDO} rm -f "/etc/apt/sources.list.d/$1.list" "/etc/apt/keyrings/$1.gpg"; SOURCES_CHANGED=1; }
rm_link_into() { local f="$1" target="$2"; [[ -L "$f" && "$(readlink -f "$f")" == "$target"* ]] && x ${SUDO} rm -f "$f"; return 0; }
SOURCES_CHANGED=0

[[ -r /etc/os-release ]] && . /etc/os-release
case "${ID:-}" in ubuntu|debian) ;; *) echo "[FAIL] ${PRETTY_NAME:-this system}: supported are Ubuntu and Debian"; exit 1;; esac

# ---- what to remove ----------------------------------------------------------
ORDER="mongosh crictl k3s minikube Docker Podman Go Node.js kubectl Helm Chrome Terraform AWS-CLI Azure-CLI gcloud psql mysql MongoDBTools sqsh Java Java-25 maven php-mysql php pip3 python3-venv socat jq Ansible ripgrep"   # runshore-sap-media-v1: + Podman and the platform script tools
NEVER="python3"
WANT=()
if [[ -s "${MANIFEST}" ]]; then
    for t in ${ORDER}; do grep -qx "${t}" "${MANIFEST}" && WANT+=("${t}"); done
fi
echo
echo " UNINSTALL PREREQUISITES -- ${PRETTY_NAME} -- what install_prereqs_linux.sh installed"
echo " record: ${MANIFEST}"
echo
if [[ ${#WANT[@]} -eq 0 ]]; then echo " Nothing recorded as installed by the installer: nothing to remove."; exit 0; fi
for t in "${WANT[@]}"; do row "-" "${t}" "will be removed"; done
grep -qxF "${NEVER}" "${MANIFEST}" 2>/dev/null && row "=" "python3" "kept (the operating system needs it)"
if printf '%s\n' "${WANT[@]}" | grep -qx k3s; then
    echo
    echo " WARNING: removing k3s deletes the local cluster and ALL its data (/var/lib/rancher/k3s),"
    echo "          including databases deployed to it. This cannot be undone."
fi
if printf '%s\n' "${WANT[@]}" | grep -qx Docker; then
    echo
    echo " WARNING: removing Docker deletes ALL its images, containers and volumes (/var/lib/docker),"
    echo "          including the minikube cluster. This cannot be undone."
fi
echo
if [[ ${YES} -eq 0 ]]; then
    read -r -p " Remove these? (Type y and Enter. Do not paste other commands while this waits.) " ans
    [[ "${ans}" == y ]] || { echo " [STOP] nothing removed"; exit 1; }
fi
[[ -n "${SUDO}" ]] && { sudo -n true 2>/dev/null || sudo -v || { echo "[FAIL] this needs sudo"; exit 1; }; }

# ---- removers ------------------------------------------------------------------
u_mongosh()  { if have npm; then x ${SUDO} env PATH="/usr/local/bin:${PATH}" npm uninstall -g mongosh; fi; rm_link_into /usr/local/bin/mongosh /usr/local/lib/node_modules; }
u_crictl()   {
    if [[ -f /usr/local/bin/crictl ]] && grep -qx '# runshore-managed-crictl-wrapper' /usr/local/bin/crictl; then
        x ${SUDO} rm -f /usr/local/bin/crictl
    fi
}

# dbplat-k3s: remove the kubectl context first (k3s-uninstall.sh may remove a kubectl that links to k3s)
u_k3s() {
    if have kubectl && [[ -f "${HOME}/.kube/config" ]]; then
        x kubectl config delete-context k3s || true; x kubectl config delete-cluster k3s || true; x kubectl config delete-user k3s || true
    fi
    x rm -f "${HOME}/.kube/k3s.yaml"
    if [[ -x /usr/local/bin/k3s-uninstall.sh ]]; then x ${SUDO} /usr/local/bin/k3s-uninstall.sh; fi
}
u_minikube() { if have minikube; then x minikube delete --all --purge; fi; x ${SUDO} rm -f /usr/local/bin/minikube; x rm -rf "${HOME}/.minikube"; }
u_Docker() {
    x ${SUDO} systemctl stop docker.socket docker containerd || true
    apt_purge docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras
    x ${SUDO} rm -rf /var/lib/docker /var/lib/containerd /etc/docker
    getent group docker >/dev/null && id -nG "${ME}" | grep -qw docker && x ${SUDO} gpasswd -d "${ME}" docker
    rm_list docker
}
u_Go()       { rm_link_into /usr/local/bin/go /usr/local/go; rm_link_into /usr/local/bin/gofmt /usr/local/go; x ${SUDO} rm -rf /usr/local/go /etc/profile.d/go.sh; }
u_Node.js()  {
    x ${SUDO} rm -rf /usr/local/lib/node_modules /usr/local/include/node /usr/local/share/doc/node /usr/local/share/man/man1/node.1 /usr/local/share/systemtap/tapsets/node.stp
    x ${SUDO} rm -f /usr/local/bin/node /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack
}
u_kubectl()  { x ${SUDO} rm -f /usr/local/bin/kubectl; }
u_Helm()     { x ${SUDO} rm -f /usr/local/bin/helm; }
u_Chrome()   { apt_purge google-chrome-stable chromium; rm_list google-chrome; }
u_Terraform(){ apt_purge terraform; rm_list hashicorp; }
u_AWS-CLI()  { x ${SUDO} rm -rf /usr/local/aws-cli; x ${SUDO} rm -f /usr/local/bin/aws /usr/local/bin/aws_completer; }
u_Azure-CLI(){ apt_purge azure-cli; rm_list microsoft; }
u_gcloud()   { apt_purge google-cloud-cli google-cloud-cli-gke-gcloud-auth-plugin; rm_list google-cloud; }
pkgs() { dpkg-query -W -f='${Package}\n' "$@" 2>/dev/null; }   # installed and known packages matching a pattern
u_psql()     { apt_purge postgresql-client postgresql-client-common $(pkgs 'postgresql-client-[0-9]*'); }
u_mysql()    { apt_purge mysql-client default-mysql-client $(pkgs 'mysql-client-[0-9]*' 'mysql-client-core-[0-9]*'); }
u_MongoDBTools() { apt_purge mongodb-database-tools; }
u_sqsh() {
    apt_purge sqsh
    if [[ -f /usr/local/bin/sqsh ]] && grep -qx '# runshore-managed-sqsh-wrapper' /usr/local/bin/sqsh; then
        x ${SUDO} rm -f /usr/local/bin/sqsh
    fi
    if [[ -d /opt/runshore/sqsh/2.5.16.1 ]]; then
        x ${SUDO} rm -rf /opt/runshore/sqsh/2.5.16.1
    fi
}
u_Java()     { apt_purge default-jre-headless $(pkgs 'openjdk-[0-9]*-jre-headless'); }
u_jq()       { apt_purge jq; }
u_ripgrep() { apt_purge ripgrep; }
# runshore-sap-media-v1: Podman (Sybase image build) and the platform script tools (installed together by
# i_scripts). Podman's images in /var/lib/containers are left in place.
u_Podman()   { apt_purge podman; }
u_Java-25()  { apt_purge openjdk-25-jdk-headless openjdk-25-jre-headless; }
u_maven()    { apt_purge maven; }
u_php-mysql(){ apt_purge php-mysql $(pkgs 'php[0-9]*-mysql'); }
u_php()      { apt_purge php-cli $(pkgs 'php[0-9]*-cli'); }
u_pip3()     { apt_purge python3-pip; }
u_python3-venv() { apt_purge python3-venv $(pkgs 'python3.[0-9]*-venv'); }
u_socat()    { apt_purge socat; }
u_Ansible()  { apt_purge ansible ansible-core; }   # dbplat-ansible-core: Ubuntu 24.04 ships /usr/bin/ansible in ansible-core

# check that a tool is really gone after its remover ran
gone() { hash -r   # dbplat-hash-fix: forget remembered command paths, so a tool deleted in this run shows as gone
    case "$1" in
    mongosh) ! have mongosh;; crictl) ! have crictl;; k3s) ! have k3s;; minikube) ! have minikube;; Docker) ! have docker;; Go) [[ ! -e /usr/local/go ]] && ! have go;;
    Node.js) [[ ! -e /usr/local/bin/node ]];; kubectl) ! have kubectl;; Helm) ! have helm;;
    Chrome) ! have google-chrome && ! have google-chrome-stable;; Terraform) ! have terraform;; AWS-CLI) ! have aws;;
    Azure-CLI) ! have az;; gcloud) ! have gcloud;; psql) ! have psql;; mysql) ! have mysql;; MongoDBTools) ! have mongodump && ! have mongorestore;; sqsh) ! have sqsh;; Java) ! have java;;
    jq) ! have jq;; Ansible) ! have ansible;;
    Podman) ! have podman;; maven) ! have mvn;; php) ! have php;; pip3) ! have pip3;; socat) ! have socat;;
    Java-25) ! { java -version 2>&1 | grep -qE 'version "(2[5-9]|[3-9][0-9])'; };;
    ripgrep) ! have rg;;
    php-mysql) ! { have php && php -m 2>/dev/null | grep -qi mysqli; };;
    python3-venv) ! python3 -c 'import ensurepip' 2>/dev/null;; esac; }

REMOVED=(); FAILED=()
for t in "${WANT[@]}"; do
    printf "  .. %-12s removing...\r" "${t}"
    echo "== ${t}" >> "${LOG}"
    "u_${t}"
    if gone "${t}"; then
        row "✓" "${t}" "removed                        "; REMOVED+=("${t}")
        x sed -i "/^${t}\$/d" "${MANIFEST}"
    else
        row "✗" "${t}" "still present (see ${LOG})     "; FAILED+=("${t}")
    fi
done
if [[ ${SOURCES_CHANGED} -eq 1 ]]; then x ${SUDO} apt-get update -y; fi
x ${SUDO} env DEBIAN_FRONTEND=noninteractive apt-get autoremove -y --purge
[[ -s "${MANIFEST}" ]] || rm -f "${MANIFEST}"

echo
echo " removed: ${#REMOVED[@]}   failed: ${#FAILED[@]}"
[[ ${#FAILED[@]} -eq 0 ]] || { echo " FAILED: ${FAILED[*]} -- details in ${LOG}"; exit 1; }
echo " Done. To check: bash scripts/install/check_prereqs.sh   (the removed tools now show as missing)"
exit 0
