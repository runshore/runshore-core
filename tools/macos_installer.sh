#!/usr/bin/env bash
# macos_installer_v2.sh -- the macOS installer avoids Homebrew source builds.
#  * Node.js, kubectl, minikube, Helm, AWS CLI, jq from the vendors' own ready-made
#    downloads (Apple silicon and Intel); mongosh via npm (like Linux)
#  * Homebrew only for apps, Terraform, gcloud, Azure CLI, Ansible, psql, mysql; it no
#    longer reinstalls everything that depends on what it installs
#  * Intel Macs get a clear notice (Homebrew dropped ready-made Intel builds, Sept 2026)
#  * client guide: Apple silicon recommended
# Then shows what is missing on this Mac and offers to install it.
set -Eeuo pipefail

REPO="${REPO:-$HOME/platforrm-db-ob-release_v1}"
LOG="$(mktemp "${TMPDIR:-/tmp}/macos_installer_v2.XXXXXX")"
exec > >(tee "$LOG") 2>&1
finish() { rc=$?; sleep 0.3; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to clipboard)"; exit $rc; }
trap finish EXIT

cd "$REPO"
INST=scripts/install/install_prereqs_macos.sh
GUIDE=docs/CLIENT_SETUP.md
DOC=docs/troubleshooting.md
echo "== macOS installer v2: vendor downloads, no Homebrew source builds =="

if pgrep -f "brew[.]rb.* install" >/dev/null 2>&1; then
  echo "[STOP] Homebrew is installing something right now -- let it finish (or Ctrl+C it), then run this again."
  exit 1
fi
for f in "$INST" "$GUIDE" "$DOC"; do
  [ -f "$f" ] || { echo "[FAIL] missing $f -- run macos_installer.sh first. Nothing changed."; exit 1; }
  if ! git diff --quiet -- "$f" || ! git diff --cached --quiet -- "$f"; then
    echo "[FAIL] $f has uncommitted changes -- commit or discard them first. Nothing changed."; exit 1
  fi
done
BK="$(mktemp -d)"; cp "$INST" "$BK/inst"; cp "$GUIDE" "$BK/guide"; cp "$DOC" "$BK/doc"
restore() { echo "[ROLLBACK] restoring the original files"; cp "$BK/inst" "$REPO/$INST"; cp "$BK/guide" "$REPO/$GUIDE"; cp "$BK/doc" "$REPO/$DOC"; }
trap 'restore' ERR

echo "[1/4] Writing $INST"
cat > "$INST" <<'INSTALLER_EOF'
#!/usr/bin/env bash
###############################################################################
# scripts/install/install_prereqs_macos.sh -- install everything the platform
# needs on a Mac (Apple silicon or Intel, macOS 13 or newer).
#
#   bash scripts/install/install_prereqs_macos.sh             # everything
#   bash scripts/install/install_prereqs_macos.sh --dry-run   # only show what is missing
#                                                    (exit 3 = something is missing)
#   bash scripts/install/install_prereqs_macos.sh --only required,kubernetes
#
# Groups:  required    Homebrew, Docker Desktop, Go 1.27, Node.js + npm, Chrome
#          kubernetes  kubectl, minikube, Helm
#          cloud       Terraform, AWS CLI, Azure CLI, Google Cloud CLI (+GKE auth)
#          scripts     python3, jq, Ansible
#          clients     database clients: psql, mysql, mongosh; Java JDK and Maven
#          extras      iTerm2
# Anything already installed is skipped. Run as your normal user (not root);
# your Mac password is asked once (Homebrew, Docker Desktop, Java JDK, Go need it).
# Maven is installed under the user's home directory and does not need sudo.
# Vendor downloads first (ready-made for Apple silicon AND Intel): Go, Node.js,
# kubectl, minikube, Helm, AWS CLI, jq; mongosh via npm. Homebrew only for the
# rest (apps, Terraform, gcloud, Azure CLI, Ansible, psql, mysql). Homebrew has
# no ready-made builds for Intel Macs (since Sept 2026): there those few may compile.
# Re-runnable. Log: ~/dbplat-install.log
###############################################################################
set -uo pipefail
GO_VERSION="${GO_VERSION:-1.27.1}"
NODE_VERSION="${NODE_VERSION:-24.11.0}"
# Use the current stable Apache Maven 3 release; override only for testing.
MAVEN_VERSION="${MAVEN_VERSION:-3.10.0}"
ONLY="all"; DRY=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --only) ONLY="${2:-all}"; shift 2 ;;
        --dry-run) DRY=1; shift ;;
        *) echo "usage: $0 [--dry-run] [--only group,group]"; exit 2 ;;
    esac
done
LOG="${HOME}/dbplat-install.log"; [[ ${DRY} -eq 1 ]] || : > "${LOG}"
want() { [[ "${ONLY}" == all || ",${ONLY}," == *",$1,"* ]]; }
DONE=(); SKIP=(); FAILED=(); TODO=()
row() { printf "  %-2s %-14s %s\n" "$1" "$2" "$3"; }
have() { command -v "$1" >/dev/null 2>&1; }
app()  { [[ -d "/Applications/$1.app" || -d "${HOME}/Applications/$1.app" ]]; }

[[ "$(uname -s)" == Darwin ]] || { echo "[FAIL] this installer is for macOS (Linux: install_prereqs_linux.sh)"; exit 1; }
[[ "$(id -u)" -ne 0 ]] || { echo "[FAIL] run as your normal user, not root (Homebrew refuses root)"; exit 1; }
case "$(uname -m)" in arm64) GOA=arm64; NA=arm64; JQA=arm64; BREW_PREFIX=/opt/homebrew ;; x86_64) GOA=amd64; NA=x64; JQA=amd64; BREW_PREFIX=/usr/local ;;
    *) echo "[FAIL] CPU $(uname -m) not supported"; exit 1 ;; esac
MAVEN_HOME="${HOME}/.local/opt/apache-maven"
export MAVEN_HOME
export PATH="${MAVEN_HOME}/bin:${HOME}/.local/bin:${BREW_PREFIX}/bin:${BREW_PREFIX}/sbin:/usr/local/go/bin:/usr/local/bin:${PATH}"
# Homebrew must not reinstall everything that depends on what it installs.
export HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1 HOMEBREW_NO_ENV_HINTS=1

# ---- checks (same rules as check_prereqs.sh) ---------------------------------
c_brew()     { have brew; }
c_docker()   { have docker || app Docker; }
c_go()       { go version 2>/dev/null | grep -qE "go${GO_VERSION%.*}(\.|[[:space:]])"; }
c_node()     { node --version 2>/dev/null | grep -qE '^v(2[0-9]|[3-9][0-9])\.'; }
c_chrome()   { app "Google Chrome"; }
c_java() {
    # Check both the runtime and compiler; a JRE without javac is insufficient.
    have java && have javac &&
        java -version >/dev/null 2>&1 &&
        javac -version >/dev/null 2>&1
}

c_maven() {
    # Confirm that Maven 3 is executable, not merely that a file named mvn exists.
    have mvn && mvn --version 2>/dev/null | grep -qE "^Apache Maven 3[.]"
}
c_gke_auth() { have gke-gcloud-auth-plugin || [[ -x "$(dirname "$(readlink -f "$(command -v gcloud)" 2>/dev/null)")/gke-gcloud-auth-plugin" ]]; }
c_iterm()    { app iTerm; }

# ---- installers ---------------------------------------------------------------
brew_i()    { brew install "$@"; }
cask_i()    { brew install --cask "$@"; }
i_brew() {
    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    eval "$("${BREW_PREFIX}/bin/brew" shellenv)"
}
i_docker()  { cask_i docker-desktop || cask_i docker; }
i_go() {
    curl -fsSL "https://go.dev/dl/go${GO_VERSION}.darwin-${GOA}.tar.gz" -o /tmp/go.tgz
    sudo rm -rf /usr/local/go && sudo mkdir -p /usr/local && sudo tar -C /usr/local -xzf /tmp/go.tgz && rm -f /tmp/go.tgz
}
i_node() {   # nodejs.org build (Homebrew would compile Node.js on an Intel Mac)
    curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-darwin-${NA}.tar.gz" -o /tmp/node.tgz
    sudo mkdir -p /usr/local && sudo tar -C /usr/local --strip-components=1 -xzf /tmp/node.tgz && rm -f /tmp/node.tgz
}
i_chrome()  { cask_i google-chrome; }
bin_i() {   # name url -> /usr/local/bin/name
    curl -fsSL "$2" -o "/tmp/$1.dl" && sudo mkdir -p /usr/local/bin && sudo install -m 0755 "/tmp/$1.dl" "/usr/local/bin/$1" && rm -f "/tmp/$1.dl"
}
i_kubectl() { bin_i kubectl "https://dl.k8s.io/release/$(curl -fsSL https://dl.k8s.io/release/stable.txt)/bin/darwin/${GOA}/kubectl"; }
i_minikube(){ bin_i minikube "https://storage.googleapis.com/minikube/releases/latest/minikube-darwin-${GOA}"; }
i_helm()    { curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | HELM_INSTALL_DIR=/usr/local/bin bash; }
i_terraform(){ brew tap hashicorp/tap && brew_i hashicorp/tap/terraform; }
i_aws() {   # AWS's own installer (universal: Apple silicon and Intel)
    curl -fsSL https://awscli.amazonaws.com/AWSCLIV2.pkg -o /tmp/AWSCLIV2.pkg && sudo installer -pkg /tmp/AWSCLIV2.pkg -target / && rm -f /tmp/AWSCLIV2.pkg
}
i_azure()   { brew_i azure-cli; }
i_gcloud()  { cask_i gcloud-cli || cask_i google-cloud-sdk; }
i_gke_auth(){ gcloud components install gke-gcloud-auth-plugin --quiet; }
i_python()  { brew_i python; }
i_jq()      { bin_i jq "https://github.com/jqlang/jq/releases/latest/download/jq-macos-${JQA}"; }
i_ansible() { brew_i ansible; }
i_psql()    { brew_i libpq && brew link --force libpq; }
i_mysql()   { brew_i mysql-client && brew link --force mysql-client; }
i_mongosh() {   # npm, like Linux (Homebrew compiles it on Intel); sudo when npm's global folder is root-owned
    npm install -g --no-audit --no-fund mongosh || sudo npm install -g --no-audit --no-fund mongosh
}
i_java()    { cask_i temurin@25; }

i_maven() {
    # Download the official Apache Maven binary archive and its SHA-512 file.
    # Maven is installed per user under ~/.local/opt, avoiding a Homebrew build.
    local base_url workdir archive checksum expected actual
    local install_dir stable_link

    base_url="https://dlcdn.apache.org/maven/maven-3/${MAVEN_VERSION}/binaries"
    workdir="$(mktemp -d "${TMPDIR:-/tmp}/runshore-maven.XXXXXX")"
    archive="${workdir}/apache-maven-${MAVEN_VERSION}-bin.tar.gz"
    checksum="${archive}.sha512"

    # Download the binary archive from the Apache distribution mirror.
    if ! curl -fsSL \
        "${base_url}/apache-maven-${MAVEN_VERSION}-bin.tar.gz" \
        -o "${archive}"; then
        echo "[FAIL] Apache Maven archive download failed."
        rm -rf "${workdir}"
        return 1
    fi

    # Retrieve the SHA-512 checksum published by Apache for this exact archive.
    if ! curl -fsSL \
        "https://downloads.apache.org/maven/maven-3/${MAVEN_VERSION}/binaries/apache-maven-${MAVEN_VERSION}-bin.tar.gz.sha512" \
        -o "${checksum}"; then
        echo "[FAIL] Apache Maven checksum download failed."
        rm -rf "${workdir}"
        return 1
    fi

    # Compare the downloaded archive against the official SHA-512 value.
    expected="$(awk 'NR == 1 { print $1; exit }' "${checksum}" | tr -d '\r\n')"
    actual="$(shasum -a 512 "${archive}" | awk '{ print $1 }')"

    if [[ ! "${expected}" =~ ^[[:xdigit:]]{128}$ ]]; then
        echo "[FAIL] Apache Maven checksum file has an unexpected format."
        rm -rf "${workdir}"
        return 1
    fi

    if [[ "${actual}" != "${expected}" ]]; then
        echo "[FAIL] Apache Maven SHA-512 verification failed; archive rejected."
        rm -rf "${workdir}"
        return 1
    fi

    # Confirm the archive can be read before extracting it.
    if ! tar -tzf "${archive}" >/dev/null 2>&1; then
        echo "[FAIL] Apache Maven archive is not a valid gzip tar file."
        rm -rf "${workdir}"
        return 1
    fi

    mkdir -p "${HOME}/.local/opt"
    install_dir="${HOME}/.local/opt/apache-maven-${MAVEN_VERSION}"
    stable_link="${MAVEN_HOME}"

    # Do not overwrite an unexpected existing directory or user-managed path.
    if [[ -e "${install_dir}" && ! -x "${install_dir}/bin/mvn" ]]; then
        echo "[FAIL] Maven installation directory exists but is incomplete:"
        echo "       ${install_dir}"
        rm -rf "${workdir}"
        return 1
    fi

    if [[ -e "${stable_link}" && ! -L "${stable_link}" ]]; then
        echo "[FAIL] Maven path exists and is not a symbolic link:"
        echo "       ${stable_link}"
        rm -rf "${workdir}"
        return 1
    fi

    # Extract only the binary distribution; source code is not built.
    if [[ ! -x "${install_dir}/bin/mvn" ]]; then
        tar -xzf "${archive}" -C "${workdir}"
        if [[ ! -x "${workdir}/apache-maven-${MAVEN_VERSION}/bin/mvn" ]]; then
            echo "[FAIL] Maven executable was not found in the extracted archive."
            rm -rf "${workdir}"
            return 1
        fi
        mv "${workdir}/apache-maven-${MAVEN_VERSION}" "${install_dir}"
    fi

    # Maintain a stable path so future version updates do not require a
    # different PATH entry in the user's shell profile.
    ln -sfn "${install_dir}" "${stable_link}"

    # Make Maven available to the installer's post-install verification step.
    export PATH="${stable_link}/bin:${PATH}"

    rm -rf "${workdir}"
}

i_iterm()   { cask_i iterm2; }

step() { # name check-function install-function
    local name="$1" check="$2" fn="$3"
    if "${check}" >/dev/null 2>&1; then row "✓" "${name}" "installed -- skipping"; SKIP+=("${name}"); return; fi
    if [[ ${DRY} -eq 1 ]]; then row "+" "${name}" "missing -- would install"; TODO+=("${name}"); return; fi
    printf "  .. %-14s installing...\r" "${name}"
    if ( set -e; "${fn}" ) >>"${LOG}" 2>&1 && "${check}" >/dev/null 2>&1; then
        row "✓" "${name}" "installed now                 "; DONE+=("${name}")
    else
        row "✗" "${name}" "FAILED (see ${LOG})          "; FAILED+=("${name}")
    fi
}
# step needs a check FUNCTION: c_<command> for the plain "is it on PATH" checks
for _c in kubectl minikube helm terraform aws az gcloud python3 jq ansible psql mysql mongosh; do
    eval "c_${_c}() { have ${_c}; }"
done

echo
INTEL_NOTE=""
[[ "$(uname -m)" == x86_64 ]] && INTEL_NOTE=" Intel Mac: Homebrew no longer has ready-made builds for Intel (since Sept 2026).
 Most tools here come from their vendors' own downloads, but Azure CLI, Ansible,
 psql and mysql still come from Homebrew and may compile -- that can take a while."
echo " INSTALL PREREQUISITES -- macOS $(sw_vers -productVersion 2>/dev/null) ($(uname -m))$([[ ${DRY} -eq 1 ]] && echo '  [dry run: nothing is installed]')"
echo
[[ -n "${INTEL_NOTE}" ]] && { echo "${INTEL_NOTE}"; echo; }

# All steps, in order. Called twice: a quiet dry pass to see what is missing,
# then (only if something is) the real pass.
run_steps() {
    echo " Homebrew"
    step Homebrew c_brew i_brew
    if ! have brew && [[ ${DRY} -eq 0 ]]; then
        echo " FAILED: Homebrew is needed for everything else -- details in ${LOG}"; exit 1
    fi
    if want required; then echo " Required"
        step "Docker Desktop" c_docker i_docker
        step Go            c_go     i_go
        step Node.js       c_node   i_node
        step Chrome        c_chrome i_chrome
    fi
    if want kubernetes; then echo " Kubernetes"
        step kubectl  c_kubectl  i_kubectl
        step minikube c_minikube i_minikube
        step Helm     c_helm     i_helm
    fi
    if want cloud; then echo " Cloud"
        step Terraform c_terraform i_terraform
        step AWS-CLI   c_aws       i_aws
        step Azure-CLI c_az        i_azure
        step gcloud    c_gcloud    i_gcloud
        have gcloud && step GKE-auth c_gke_auth i_gke_auth
    fi
    if want scripts; then echo " Platform scripts"
        step python3 c_python3 i_python
        step jq      c_jq      i_jq
        step Ansible c_ansible i_ansible
    fi
    if want clients; then echo " Database clients / Java build tools"
        step psql    c_psql    i_psql
        step mysql   c_mysql   i_mysql
        step mongosh c_mongosh i_mongosh
        step "Java JDK" c_java  i_java
        step Maven       c_maven i_maven
    fi
    if want extras; then echo " Extras"
        step iTerm2 c_iterm i_iterm
    fi
}

# Dry pass first: nothing missing = no password, nothing touched.
PLAN="$(mktemp "${TMPDIR:-/tmp}/dbplat-prereq-plan.XXXXXX" 2>/dev/null)" || PLAN="${HOME}/.dbplat-prereq-plan.$$"
REAL=$(( 1 - DRY )); DRY=1
run_steps > "${PLAN}" 2>&1
DRY=$(( 1 - REAL ))
if [[ ${DRY} -eq 1 || ${#TODO[@]} -eq 0 ]]; then
    cat "${PLAN}"
else
    # Inspect the dry-run results before clearing TODO. Otherwise the
    # installer would incorrectly conclude that no administrator access
    # is needed, even when system-wide tools are missing.
    NEEDS_SUDO=0
    for item in "${TODO[@]}"; do
        case "${item}" in
            Maven) ;;
            *) NEEDS_SUDO=1 ;;
        esac
    done

    # Start fresh result lists for the real installation pass.
    TODO=(); SKIP=()

    if [[ "${NEEDS_SUDO}" -eq 1 ]]; then
        # Request the Mac password once and keep sudo credentials fresh while
        # system-wide tools such as the JDK and Go are being installed.
        echo " Your Mac password may be asked once for system-wide installations."
        sudo -v || { echo "[FAIL] the installer needs your Mac password (sudo)"; exit 1; }
        ( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 50; done ) &
        KEEPALIVE=$!
        trap 'kill ${KEEPALIVE} 2>/dev/null' EXIT
    else
        echo " Maven installs under ${HOME}/.local; no administrator password is needed."
    fi

    run_steps
    # New Terminal windows find Homebrew tools too.
    if [[ ${DRY} -eq 0 ]] && have brew; then
        for rc in "${HOME}/.zprofile" "${HOME}/.bash_profile"; do
            grep -qs 'brew shellenv' "${rc}" || printf '\neval "$(%s/bin/brew shellenv)"\n' "${BREW_PREFIX}" >> "${rc}"
        done
        grep -qs '/usr/local/go/bin' "${HOME}/.zprofile" || printf 'export PATH="/usr/local/go/bin:$PATH"\n' >> "${HOME}/.zprofile"
        grep -qs '/usr/local/go/bin' "${HOME}/.bash_profile" || printf 'export PATH="/usr/local/go/bin:$PATH"\n' >> "${HOME}/.bash_profile"
        if want clients; then
            for rc in "${HOME}/.zprofile" "${HOME}/.bash_profile"; do
                if c_java && ! grep -qs 'JAVA_HOME=' "${rc}"; then
                    printf '\nexport JAVA_HOME="$(/usr/libexec/java_home)"\n' >> "${rc}"
                fi
                if [[ -x "${MAVEN_HOME}/bin/mvn" ]] && ! grep -qs 'MAVEN_HOME/bin' "${rc}"; then
                    printf '\nexport MAVEN_HOME="$HOME/.local/opt/apache-maven"\nexport PATH="$MAVEN_HOME/bin:$PATH"\n' >> "${rc}"
                fi
            done
        fi
    fi
fi
rm -f "${PLAN}"

# Docker Desktop must be running for the Docker and Kubernetes scopes.
if [[ ${DRY} -eq 0 ]] && want required && app Docker && ! docker info >/dev/null 2>&1; then
    echo
    echo " Starting Docker Desktop (first start: accept its terms in the Docker window)..."
    open -a Docker >>"${LOG}" 2>&1 || true
    for _ in $(seq 1 60); do docker info >/dev/null 2>&1 && break; sleep 3; done
    if docker info >/dev/null 2>&1; then row "✓" "Docker engine" "running"
    else row "!" "Docker engine" "not answering yet -- finish Docker Desktop's first-start window, then run this again"; fi
fi

echo
if [[ ${DRY} -eq 1 ]]; then
    echo " missing (would install): ${#TODO[@]}   already there: ${#SKIP[@]}"
    [[ ${#TODO[@]} -eq 0 ]] && exit 0
    echo " ${TODO[*]}"
    exit 3
fi
echo " installed now: ${#DONE[@]}   already there (skipped): ${#SKIP[@]}   failed: ${#FAILED[@]}"
[[ ${#DONE[@]} -eq 0 ]] || echo " Open a new Terminal window so it finds the new tools."
[[ ${#FAILED[@]} -eq 0 ]] || { echo " FAILED: ${FAILED[*]} -- details in ${LOG}"; exit 1; }
exit 0
INSTALLER_EOF
chmod +x "$INST"
bash -n "$INST"

echo "[2/4] Client guide + troubleshooting"
python3 - "$GUIDE" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
old = "**Machine:** a Mac (macOS 13 or newer, Apple silicon or Intel).\n"
new = ("**Machine:** a Mac (macOS 13 or newer). **Apple silicon recommended:** Homebrew no\n"
       "longer has ready-made builds for Intel Macs (since September 2026), so on an Intel\n"
       "Mac the few tools that come from Homebrew (Azure CLI, Ansible, psql, mysql) may\n"
       "compile and take a long time to install.\n")
if "Apple silicon recommended" not in s:
    if s.count(old) != 1: sys.exit("ANCHOR guide Machine line not found")
    s = s.replace(old, new)
old_tools = "| Database clients | psql, mysql, mongosh, Java (for the MongoDB workload) |"
new_tools = ("| Database clients | psql, mysql, mongosh |\\n"
             "| Java build tools | Eclipse Temurin JDK 25 LTS (`java`, `javac`, `jar`, `javadoc`) and Apache Maven 3.10.0+ |")
if old_tools in s:
    s = s.replace(old_tools, new_tools)
elif new_tools not in s:
    sys.exit("ANCHOR Java/Maven tools table not found")

old_password = ("Anything already installed is left alone. Your Mac password is asked once\\n"
                "(Homebrew, Docker Desktop, Java and Go install system-wide). The log is\\n"
                "`~/dbplat-install.log`. On the first start of Docker Desktop, accept its terms\\n"
                "in the Docker window.")
new_password = ("Anything already installed is left alone. Your Mac password is asked once\\n"
                "(Homebrew, Docker Desktop, the JDK and Go install system-wide). Maven is\\n"
                "installed under your home directory. The log is `~/dbplat-install.log`.\\n"
                "On the first start of Docker Desktop, accept its terms in the Docker window.")
if old_password in s:
    s = s.replace(old_password, new_password)
elif new_password not in s:
    sys.exit("ANCHOR installer password note not found")

open(p, "w").write(s)
PY
if ! grep -q "dbplat-mac-vendor-downloads" "$DOC"; then
cat >> "$DOC" <<'DOC_EOF'

### macOS installer: "Installing mongosh dependency: cmake" ... long build, then FAILED
<!-- dbplat-mac-vendor-downloads -->
**Why:** on an Intel Mac Homebrew has no ready-made builds any more (Tier 3 since Sept 2026), so
`brew install mongosh` compiled cmake, OpenSSL, Python and more for about an hour, then failed on
sphinx-doc. **Now:** the installer takes Node.js, kubectl, minikube, Helm, AWS CLI and jq from the
vendors' own downloads and mongosh from npm -- ready-made on Apple silicon and Intel. Homebrew is
used only for apps, Terraform, gcloud, Azure CLI, Ansible, psql and mysql, and no longer
reinstalls their dependents. On Intel those may still compile; Apple silicon is recommended.
DOC_EOF
fi

echo "[3/4] Commit"
trap - ERR
git add "$INST" "$GUIDE" "$DOC"
if git diff --cached --quiet; then
  echo "[OK] Already up to date -- nothing to commit."
else
  git commit -q -m "macOS installer: vendor downloads + mongosh via npm (no Homebrew source builds on Intel)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01VcfduKZzp9pkAgs8hjnvbW"
  echo "[OK] Committed $(git rev-parse --short HEAD)"
fi

echo
echo "[4/4] This Mac"
rc=0; bash "$INST" --dry-run || rc=$?
if [[ $rc -eq 3 ]]; then
  printf "Install the missing tools now? [y/N] (Type y and Enter. Do not paste other commands while this waits.) "
  read -r ans </dev/tty || ans=""
  if [[ "$ans" == y || "$ans" == Y ]]; then
    bash "$INST" || echo "[WARN] the installer reported a failure -- see ~/dbplat-install.log"
  else
    echo "Nothing installed. Later: bash $INST"
  fi
fi
