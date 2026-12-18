#!/usr/bin/env bash
###############################################################################
# scripts/install/check_prereqs.sh -- what does this machine need?
# Checks only; installs nothing. Exit 1 when a REQUIRED tool is missing.
#   ✓ installed -- skipping      ✗ MISSING (required)      - not installed (when needed)
###############################################################################
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=versions.env
source "${SCRIPT_DIR}/versions.env"
EXPECTED_GO_MAJOR="${RUNSHORE_GO_VERSION%%.*}"
EXPECTED_GO_MINOR="$(printf '%s' "${RUNSHORE_GO_VERSION}" | cut -d. -f2)"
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
    if go version 2>/dev/null | grep -qE "go${EXPECTED_GO_MAJOR}\.${EXPECTED_GO_MINOR}(\.|[[:space:]])"; then
        row "✓" "Go" "installed -- skipping   $(go version | cut -d' ' -f3)"
    else
        row "✗" "Go" "wrong version: $(go version | cut -d' ' -f3) -- setup needs Go ${EXPECTED_GO_MAJOR}.${EXPECTED_GO_MINOR}.x"; MISSING=$((MISSING+1))
    fi
else row "✗" "Go" "MISSING -- required (Go ${EXPECTED_GO_MAJOR}.${EXPECTED_GO_MINOR}.x)"; MISSING=$((MISSING+1)); fi
if command -v node >/dev/null 2>&1; then
    NM="$(node --version 2>/dev/null | sed -E 's/^v([0-9]+).*/\1/')"
    if [[ "${NM}" =~ ^[0-9]+$ && "${NM}" -ge 20 ]]; then row "✓" "Node.js" "installed -- skipping   $(node --version)"
    else row "✗" "Node.js" "too old: $(node --version) -- needs 20 or newer"; MISSING=$((MISSING+1)); fi
else row "✗" "Node.js" "MISSING -- required (20 or newer)"; MISSING=$((MISSING+1)); fi
tool required npm npm npm --version
row "i" "Browser" "not installed by RunShore; use your Mac, Windows or Linux browser"

section "Kubernetes (default local learning environment)"
if [[ -d /run/systemd/system ]]; then row "✓" "systemd" "running"
else row "✗" "systemd" "MISSING -- required by K3s; enable systemd before installing"; MISSING=$((MISSING+1)); fi
tool required kubectl kubectl kubectl version --client
if command -v k3s >/dev/null 2>&1; then
    if systemctl is-active -q k3s 2>/dev/null; then
        row "✓" "k3s" "installed and active   $(head1 k3s --version)"
        # runshore-k3s-context: k3s alone is not enough -- RunShore talks to it through context 'k3s'.
        # Missing context = setup runs the installer, which writes it (fixes a WSL distro built without it).
        if kubectl config get-contexts -o name 2>/dev/null | grep -qx k3s; then
            row "✓" "context" "kubectl context 'k3s'"
        else
            row "✗" "context" "kubectl context 'k3s' MISSING -- the installer writes it (Kubernetes group)"
            MISSING=$((MISSING+1))
        fi
    else
        row "✗" "k3s" "installed but not active -- start with: sudo systemctl start k3s"
        MISSING=$((MISSING+1))
    fi
else
    row "✗" "k3s" "MISSING -- required local Kubernetes runtime (containerd)"
    MISSING=$((MISSING+1))
fi
tool required Helm helm helm version --short

section "Cloud scopes (AWS / Azure / GCP)"
tool "needed for any cloud"  Terraform terraform terraform version
tool "needed for AWS"        AWS-CLI   aws       aws --version
tool "needed for Azure"      Azure-CLI az        az version --query '"azure-cli"' -o tsv
tool "needed for GCP"        gcloud    gcloud    gcloud --version

section "Used by platform scripts"
tool required python3 python3 python3 --version
# runshore-app-tools: the client apps need these (Django: venv, pip; Customer Orders: maven; WordPress: php, php-mysql).
# Linux only: install_prereqs_linux.sh installs them. Missing -> setup runs the installer.
if [ "$(uname -s)" = Linux ]; then
  if python3 -c 'import ensurepip, venv' >/dev/null 2>&1; then row "✓" "python3-venv" "installed -- skipping"
  else row "✗" "python3-venv" "missing -- Django"; MISSING=$((MISSING+1)); fi
  tool required pip3 pip3 pip3 --version
  tool required maven mvn mvn -v
  tool required php php php -v
  if php -m 2>/dev/null | grep -qi mysqli; then row "✓" "php-mysql" "installed -- skipping"
  else row "✗" "php-mysql" "missing -- WordPress"; MISSING=$((MISSING+1)); fi
fi
tool required ripgrep rg rg --version
tool required jq jq jq --version
tool required ripgrep rg rg --version

section "Database clients"
tool "database client"      psql    psql    psql --version
tool "database client"      mysql   mysql   mysql --version
tool "Sybase client"       sqsh    sqsh    sqsh -v
# dbplat-mongosh-pin: on PATH is not enough -- a broken npm release is installed but does not start
if mongosh --version >/dev/null 2>&1; then row "✓" "mongosh" "installed -- skipping   $(mongosh --version 2>/dev/null | head -1)"
elif command -v mongosh >/dev/null 2>&1; then row "✗" "mongosh" "installed but does not start -- run the installer again (it pins a working version)"; MISSING=$((MISSING+1))
else row "-" "mongosh" "not installed -- database client"; fi
# dbplat-mac-installer: /usr/bin/java on macOS is only a stub until a JDK exists.
# runshore-java25-v1: the Customer Orders app (Spring Boot, pom java.version 25) needs Java 25 or newer.
JMAJ="$(java -version 2>&1 | sed -nE 's/.*version "([0-9]+)[^"]*".*/\1/p' | head -n 1)"
if java -version >/dev/null 2>&1 && [[ "${JMAJ}" =~ ^[0-9]+$ && "${JMAJ}" -ge 25 ]]; then row "✓" "java" "installed -- skipping   $(java -version 2>&1 | grep -m1 -i version | cut -c1-45)"
elif java -version >/dev/null 2>&1; then row "✗" "java" "too old: $(java -version 2>&1 | grep -m1 -i version | cut -c1-40) -- needs 25 or newer (Customer Orders app)"; MISSING=$((MISSING+1))
else row "✗" "java" "MISSING -- required: Java 25 or newer (Customer Orders app)"; MISSING=$((MISSING+1)); fi

if [[ ${IS_WSL} -eq 1 ]]; then
    section "WSL 2 (Windows)"
    MEMG=$(awk '/MemTotal/{printf "%.0f", $2/1024/1024}' /proc/meminfo)
    if [[ "${MEMG}" -ge 12 ]]; then row "✓" "Memory" "${MEMG} GiB for Linux -- enough for the full platform"
    else row "-" "Memory" "${MEMG} GiB for Linux -- enough for setup and a small cluster; the full platform needs 12+ (memory= in .wslconfig)"; fi
    if [[ -d /run/systemd/system ]]; then row "✓" "systemd" "running"; else row "-" "systemd" "off -- [boot] systemd=true in /etc/wsl.conf, then wsl --shutdown"; fi
fi

echo
if [[ ${MISSING} -gt 0 ]]; then echo " ${MISSING} required tool(s) missing (✗ above). Install them, then run this again."; exit 1; fi
echo " All required tools are present."
exit 0
