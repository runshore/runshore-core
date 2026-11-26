#!/usr/bin/env bash
# >>> dbplat-ensure-docker >>>
# Start Docker automatically (no manual step needed).
_dbplat_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if [ -f "$_dbplat_root/scripts/lib/ensure_docker.sh" ]; then
  . "$_dbplat_root/scripts/lib/ensure_docker.sh"
  dbplat_ensure_docker || exit 1
fi
# <<< dbplat-ensure-docker <<<
###############################################################################
# scripts/release/install_test_docker.sh [vX.Y.Z] -- install the release on a CLEAN Linux
# machine (a Docker container), as a brand-new user would.
#   - container: Debian + only the required tools (Go 1.27, Node 24, Chromium)
#     -- the first run builds this base image once (~5 min), then it is reused
#   - the tarball is copied in read-only; the install runs as a normal user
#   - checks: prerequisites, manage-stack.sh full, API / proxy / UI answer,
#     no credentials, then setup (you watch it, press Q to leave)
#   - the container is deleted at the end; a log is kept in ~/install-test/
# Your running platform is NOT stopped (the container has its own ports).
# Nothing is deployed. Needs Docker Desktop running.
###############################################################################
set -uo pipefail
REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "[FAIL] run inside the repo"; exit 2; }
VER="${1:-$(git -C "${REPO}" tag -l 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -1)}"
REL="${REL_DIR:-${HOME}/platform-releases/${VER}}"   # REL_DIR: test a tarball from another folder
TBN="database-assessment-platform-${VER}.tar.gz"
[[ -f "${REL}/${TBN}" ]] || { echo "[FAIL] ${REL}/${TBN} not found"; exit 1; }
docker info >/dev/null 2>&1 || { echo "[FAIL] Docker Desktop is not running -- start it, then run this again"; exit 1; }
IMG="dbplat-install-test:base"
LOGDIR="${HOME}/install-test"; mkdir -p "${LOGDIR}"
LOG="${LOGDIR}/docker-${VER}-$(date +%Y%m%d-%H%M%S).log"
T="$(mktemp -d)"; trap 'rm -rf "${T}"' EXIT; mkdir -p "${T}/logs"; chmod 777 "${T}/logs"
line() { echo "=================================================="; }

line; echo " INSTALL TEST IN A CLEAN LINUX CONTAINER -- ${VER}"; line
if docker image inspect "${IMG}" >/dev/null 2>&1; then
    echo "  base image ${IMG} exists -- reusing"
else
    echo "  building base image (first time only, ~5 min)..."
    cat > "${T}/Dockerfile" <<'DF'
FROM debian:bookworm-slim
ARG GO_VERSION=1.27.1
ARG NODE_VERSION=24.11.0
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git lsof procps psmisc python3 jq xz-utils build-essential chromium sudo \
    && rm -rf /var/lib/apt/lists/*
RUN ARCH="$(dpkg --print-architecture)"; \
    case "$ARCH" in amd64) NA=x64;; arm64) NA=arm64;; *) echo "unsupported $ARCH"; exit 1;; esac; \
    curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-${ARCH}.tar.gz" | tar -xz -C /usr/local; \
    curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${NA}.tar.xz" | tar -xJ -C /usr/local --strip-components=1
ENV PATH=/usr/local/go/bin:$PATH
RUN useradd -m -s /bin/bash newuser
USER newuser
WORKDIR /home/newuser
DF
    docker build -t "${IMG}" "${T}" >>"${LOG}" 2>&1 || { echo "[FAIL] image build failed -- last lines:"; tail -15 "${LOG}" | sed 's/^/    /'; exit 1; }
    echo "  base image built"
fi

cat > "${T}/inside.sh" <<'IN'
#!/usr/bin/env bash
set -uo pipefail
VER="$1"; TBN="database-assessment-platform-${VER}.tar.gz"; APP="${HOME}/database-assessment-platform-${VER}"
PASS=0; FAIL=0
ok()  { echo "  PASS  $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL  $*"; FAIL=$((FAIL+1)); }
finish() { printf '\n==================================================\n RESULT: %s passed, %s failed\n==================================================\n' "${PASS}" "${FAIL}" | tee -a /logs/run.log; exit 0; }
exec > >(tee -a /logs/run.log) 2>&1
echo " machine: $(. /etc/os-release; echo "${PRETTY_NAME}"), user: $(whoami), home: ${HOME}"
echo " 1. copy and unpack (as a new user would)"
cp /release/"${TBN}" /release/"${TBN}".sha256 "${HOME}/"
( cd "${HOME}" && sha256sum -c <(awk '{print $1"  "$2}' "${TBN}.sha256") >/dev/null 2>&1 ) && ok "checksum matches" || bad "checksum"
tar -xzf "${HOME}/${TBN}" -C "${HOME}" 2>"${HOME}/tar.err" && ok "unpacked" || { bad "unpack"; finish; }
nx="$(grep -c 'LIBARCHIVE.xattr' "${HOME}/tar.err" 2>/dev/null || true)"
[[ "${nx:-0}" -gt 0 ]] && bad "tarball carries macOS file attributes: ${nx} 'Ignoring unknown extended header' warnings on Linux (packaging fix needed)"
cd "${APP}"
echo " 2. README step 1: check prerequisites"
bash scripts/install/check_prereqs.sh && ok "required tools present" || bad "required tools missing"
echo " 3. README step 2: bash scripts/runtime/manage-stack.sh full"
if bash scripts/runtime/manage-stack.sh full > "${HOME}/stack.log" 2>&1; then ok "manage-stack.sh full worked"
else bad "manage-stack.sh full failed -- last lines:"; tail -15 "${HOME}/stack.log" | sed 's/^/        /'; finish; fi
grep -q '\[SETUP\] installing npm packages' "${HOME}/stack.log" && ok "npm packages installed automatically"
ui=000; for i in $(seq 1 30); do ui="$(curl -s -o /dev/null -w '%{http_code}' -m 5 http://localhost:5173/ || true)"; [[ "${ui}" == 200 ]] && break; sleep 3; done
for p in 8080 9999 5173; do lsof -ti :"${p}" -sTCP:LISTEN >/dev/null 2>&1 && ok "port ${p} listening" || bad "port ${p} not listening"; done
if ! lsof -ti :9999 -sTCP:LISTEN >/dev/null 2>&1; then
    echo "        --- why the proxy (:9999) is not running"
    pgrep -af 'proxy.js' | sed 's/^/        process: /' || echo "        no proxy.js process"
    for f in $(find "${APP}" /tmp -maxdepth 4 -name '*.log' -newer "${HOME}/${TBN}" 2>/dev/null | grep -i -E 'proxy|node|ui' ); do
        echo "        log: ${f#${APP}/}"; tail -15 "${f}" | sed 's/^/          /'
    done
    grep -n -i -E 'proxy|9999' "${HOME}/stack.log" | tail -8 | sed 's/^/        stack.log: /'
fi
code="$(curl -s -o /dev/null -w '%{http_code}' -m 10 'http://localhost:8080/api/v1/admin/credentials?scope=docker')"
[[ "${code}" == 200 ]] && ok "API answers (HTTP 200)" || bad "API answered HTTP ${code}"
n="$(curl -s -m 10 'http://localhost:8080/api/v1/admin/credentials?scope=docker' | grep -o '"configured":true' | wc -l | tr -d ' ')"
[[ "${n}" == 0 ]] && ok "no credentials on a fresh install" || bad "${n} credential(s) configured"
[[ "${ui}" == 200 ]] && ok "UI answers at http://localhost:5173" || bad "UI answered HTTP ${ui}"
sleep 1; exec >/dev/tty 2>&1
echo " 4. README step 4: bash setup/setup.sh  -- watch it, press Q to leave"
echo " (Press Enter to start setup.)"; read -r _
bash setup/setup.sh && ok "setup ran and exited cleanly" || bad "setup exited with an error"
bash scripts/runtime/manage-stack.sh stop >/dev/null 2>&1
finish
IN
chmod +x "${T}/inside.sh"

echo "  starting a fresh container (deleted afterwards); log: ${LOG}"
echo
docker run --rm -it --name dbplat-install-test \
    -v "${REL}:/release:ro" -v "${T}/inside.sh:/inside.sh:ro" -v "${T}/logs:/logs" \
    "${IMG}" bash /inside.sh "${VER}"
cat "${T}/logs/run.log" >> "${LOG}" 2>/dev/null
echo
echo " Container deleted. Log: ${LOG}"
echo " (The base image stays for next time; remove it with: docker rmi ${IMG})"
exit 0
