#!/usr/bin/env bash
###############################################################################
# scripts/install/check_prereqs.sh -- what does this machine need?
# Checks only; installs nothing. Exit 1 when a REQUIRED tool is missing.
#   ✓ installed -- skipping      ✗ MISSING (required)      - not installed (when needed)
###############################################################################
set -uo pipefail
MISSING=0
row()  { printf "  %s %-11s %s\n" "$1" "$2" "$3"; }
head1() { "$@" 2>/dev/null | head -1 | cut -c1-55; }
tool() { # need name command version-command...
    local need="$1" name="$2" cmd="$3"; shift 3
    if command -v "${cmd}" >/dev/null 2>&1; then row "✓" "${name}" "installed -- skipping   $(head1 "$@")"
    elif [[ "${need}" == required ]]; then row "✗" "${name}" "MISSING -- required"; MISSING=$((MISSING+1))
    else row "-" "${name}" "not installed -- ${need}"; fi
}
section() { printf "\n %s\n" "$1"; }
# dbplat-wsl: Ubuntu under WSL 2 on Windows
IS_WSL=0; { [[ -n "${WSL_DISTRO_NAME:-}" ]] || grep -qi microsoft /proc/version 2>/dev/null; } && IS_WSL=1

echo
echo " PREREQUISITES"
section "Required"
if command -v go >/dev/null 2>&1; then
    if go version 2>/dev/null | grep -qE 'go1\.27(\.|[[:space:]])'; then row "✓" "Go" "installed -- skipping   $(go version | cut -d' ' -f3)"
    else row "✗" "Go" "wrong version: $(go version | cut -d' ' -f3) -- setup needs Go 1.27.x"; MISSING=$((MISSING+1)); fi
else row "✗" "Go" "MISSING -- required (Go 1.27.x)"; MISSING=$((MISSING+1)); fi
if command -v node >/dev/null 2>&1; then
    NM="$(node --version 2>/dev/null | sed -E 's/^v([0-9]+).*/\1/')"
    if [[ "${NM}" =~ ^[0-9]+$ && "${NM}" -ge 20 ]]; then row "✓" "Node.js" "installed -- skipping   $(node --version)"
    else row "✗" "Node.js" "too old: $(node --version) -- needs 20 or newer"; MISSING=$((MISSING+1)); fi
else row "✗" "Node.js" "MISSING -- required (20 or newer)"; MISSING=$((MISSING+1)); fi
tool required npm npm npm --version
CHROME=""
for p in "/Applications/Google Chrome.app" "${HOME}/Applications/Google Chrome.app"; do [[ -d "${p}" ]] && CHROME="${p}"; done
for c in google-chrome google-chrome-stable chromium chromium-browser; do [[ -z "${CHROME}" ]] && command -v "${c}" >/dev/null 2>&1 && CHROME="${c}"; done
if [[ ${IS_WSL} -eq 1 ]]; then   # the UI runs in the Windows browser
    for p in "/mnt/c/Program Files/Google/Chrome/Application/chrome.exe" "/mnt/c/Program Files (x86)/Google/Chrome/Application/chrome.exe"; do [[ -f "${p}" ]] && CHROME="${p}"; done
fi
if [[ -n "${CHROME}" ]]; then row "✓" "Chrome" "installed -- skipping$( [[ "${CHROME}" == /mnt/* ]] && echo "   (Chrome on Windows)")"
elif [[ ${IS_WSL} -eq 1 ]]; then row "✗" "Chrome" "MISSING -- install Chrome on Windows (the platform UI is tested in Chrome)"; MISSING=$((MISSING+1))
else row "✗" "Chrome" "MISSING -- required (the platform UI is tested in Chrome)"; MISSING=$((MISSING+1)); fi

# dbplat-k3s: the Docker scope is hidden; Docker is only needed on macOS (minikube runs on Docker Desktop)
if [[ "$(uname -s)" == Darwin ]]; then
section "Docker (runs minikube on macOS)"
if command -v docker >/dev/null 2>&1; then
    if docker info >/dev/null 2>&1; then row "✓" "Docker" "installed -- skipping   $(docker --version | cut -c1-40)"
    elif [[ "$(uname -s)" == Darwin ]]; then row "✓" "Docker" "installed -- skipping   (Docker Desktop is not running -- start it before deploying)"
    elif [[ ${IS_WSL} -eq 1 && -e /mnt/wsl/docker-desktop ]]; then row "✓" "Docker" "installed -- skipping   (Docker Desktop on Windows is not running -- start it)"
    else row "✓" "Docker" "installed -- skipping   (engine not answering: sudo systemctl start docker, or log in again for the docker group)"; fi
else row "-" "Docker" "not installed -- needed for the Docker scope"; fi
fi

section "Kubernetes scope"
tool "needed for Kubernetes" kubectl  kubectl  kubectl version --client
# dbplat-k3s: local Kubernetes is minikube on macOS and k3s on Linux / WSL 2
if [[ "$(uname -s)" == Darwin ]]; then
    tool "needed for Kubernetes" minikube minikube minikube version --short
else
    if command -v k3s >/dev/null 2>&1; then
        if systemctl is-active -q k3s 2>/dev/null; then row "✓" "k3s" "installed -- skipping   $(head1 k3s --version)"
        else row "✓" "k3s" "installed -- skipping   (service not running: sudo systemctl start k3s)"; fi
    else row "-" "k3s" "not installed -- needed for Kubernetes"; fi
fi
tool "needed for Kubernetes" Helm     helm     helm version --short

section "Cloud scopes (AWS / Azure / GCP)"
tool "needed for any cloud"  Terraform terraform terraform version
tool "needed for AWS"        AWS-CLI   aws       aws --version
tool "needed for Azure"      Azure-CLI az        az version --query '"azure-cli"' -o tsv
tool "needed for GCP"        gcloud    gcloud    gcloud --version

section "Used by platform scripts"
tool "some scripts need it"  python3 python3 python3 --version
tool "some scripts need it"  jq      jq      jq --version

section "Database clients"
tool "database client"      psql    psql    psql --version
tool "database client"      mysql   mysql   mysql --version
# dbplat-mongosh-pin: on PATH is not enough -- a broken npm release is installed but does not start
if mongosh --version >/dev/null 2>&1; then row "✓" "mongosh" "installed -- skipping   $(mongosh --version 2>/dev/null | head -1)"
elif command -v mongosh >/dev/null 2>&1; then row "✗" "mongosh" "installed but does not start -- run the installer again (it pins a working version)"; MISSING=$((MISSING+1))
else row "-" "mongosh" "not installed -- database client"; fi
# dbplat-mac-installer: /usr/bin/java on macOS is only a stub until a JDK exists.
if java -version >/dev/null 2>&1; then row "✓" "java" "installed -- skipping   $(java -version 2>&1 | grep -m1 -i version | cut -c1-45)"
else row "-" "java" "not installed -- database client"; fi

if [[ ${IS_WSL} -eq 1 ]]; then
    section "WSL 2 (Windows)"
    MEMG=$(awk '/MemTotal/{printf "%.0f", $2/1024/1024}' /proc/meminfo)
    if [[ "${MEMG}" -ge 12 ]]; then row "✓" "Memory" "${MEMG} GiB for Linux -- enough for the full platform"
    else row "-" "Memory" "${MEMG} GiB for Linux -- enough for setup and a small cluster; the full platform needs 12+ (memory= in .wslconfig)"; fi
    if [[ -d /run/systemd/system ]]; then row "✓" "systemd" "running"; else row "-" "systemd" "off -- [boot] systemd=true in /etc/wsl.conf, then wsl --shutdown"; fi
fi
if [[ "$(uname -s)" == Darwin ]]; then
    section "Optional"
    if [[ -d /Applications/iTerm.app || -d "${HOME}/Applications/iTerm.app" ]]; then row "✓" "iTerm2" "installed -- skipping"
    else row "-" "iTerm2" "not installed -- optional, handy for developers"; fi
fi
echo
if [[ ${MISSING} -gt 0 ]]; then echo " ${MISSING} required tool(s) missing (✗ above). Install them, then run this again."; exit 1; fi
echo " All required tools are present."
exit 0
