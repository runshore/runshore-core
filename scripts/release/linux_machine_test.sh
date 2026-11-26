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
# scripts/release/linux_machine_test.sh [vX.Y.Z | --worktree]
# A BRAND-NEW Ubuntu 24.04 machine (container) with only a sudo user, set up
# exactly as a client would:
#   1. unpack the release
#   2. bash scripts/install/install_prereqs_linux.sh   (installs everything)
#   3. bash scripts/install/check_prereqs.sh            (all required present)
#   4. the tools really work: Docker runs a container, kubectl/minikube/helm,
#      terraform/aws/az/gcloud, psql/mysql/mongosh answer
# Saves the installed machine as image dbplat-linux-machine:installed (+ its
# Docker data in volume dbplat-linux-docker) for the next test stages
# (Docker scope, Kubernetes, clouds). Your Mac, repo and platform are untouched.
#   --worktree  tests your current files (incl. uncommitted edits)
#   --clean     removes the saved machine, image and volume
###############################################################################
set -uo pipefail
REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "[FAIL] run inside the repo"; exit 2; }
NAME="dbplat-linux"; BASE="dbplat-bare-ubuntu:24.04"; SAVED="dbplat-linux-machine:installed"; VOL="dbplat-linux-docker"
if [[ "${1:-}" == --clean ]]; then docker rm -f -v "${NAME}" >/dev/null 2>&1; docker rmi -f "${SAVED}" "${BASE}" >/dev/null 2>&1; docker volume rm "${VOL}" >/dev/null 2>&1; echo "removed"; exit 0; fi
MODE="${1:-$(git -C "${REPO}" tag -l 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -1)}"
LOG="${HOME}/install-test/linux-machine-$(date +%Y%m%d-%H%M%S).log"; mkdir -p "$(dirname "${LOG}")"
T="$(mktemp -d)"; trap 'rm -rf "${T}"' EXIT
PASS=0; FAIL=0
ok()  { echo "  PASS  $*" | tee -a "${LOG}"; PASS=$((PASS+1)); }
bad() { echo "  FAIL  $*" | tee -a "${LOG}"; FAIL=$((FAIL+1)); }
line() { echo "=================================================="; }
docker info >/dev/null 2>&1 || { echo "[FAIL] Docker Desktop is not answering -- RESTART_START_MINIKUBE=0 bash platform/local/docker/restart.sh"; exit 1; }

line; echo " BRAND-NEW LINUX MACHINE -- ${MODE}"; line
if [[ "${MODE}" == --worktree ]]; then
    PKG="dbplat-worktree"; mkdir -p "${T}/${PKG}"
    ( cd "${REPO}" && git ls-files -co --exclude-standard -z | tar --null -T - -cf - ) | tar -xf - -C "${T}/${PKG}"
    TF=""; tar --version 2>/dev/null | grep -qi bsdtar && TF="--no-xattrs --no-mac-metadata"
    COPYFILE_DISABLE=1 tar ${TF} -czf "${T}/pkg.tgz" -C "${T}" "${PKG}"
else
    PKG="database-assessment-platform-${MODE}"; TB="${HOME}/platform-releases/${MODE}/${PKG}.tar.gz"
    [[ -f "${TB}" ]] || { echo "[FAIL] ${TB} not found"; exit 1; }
    cp "${TB}" "${T}/pkg.tgz"
fi

echo " 1. bare Ubuntu 24.04 with one sudo user (nothing else installed)"
if ! docker image inspect "${BASE}" >/dev/null 2>&1; then
    printf 'FROM ubuntu:24.04\nRUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends sudo ca-certificates && rm -rf /var/lib/apt/lists/*\nRUN useradd -m -s /bin/bash client && echo "client ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/client\nUSER client\nWORKDIR /home/client\n' > "${T}/Dockerfile"
    docker build -t "${BASE}" "${T}" >>"${LOG}" 2>&1 || { bad "could not build the bare machine image"; exit 1; }
fi
docker rm -f -v "${NAME}" >/dev/null 2>&1 || true
docker run -d --name "${NAME}" --privileged --hostname client-linux -v "${VOL}:/var/lib/docker" "${BASE}" sleep infinity >/dev/null \
    && ok "bare machine started" || { bad "could not start the machine"; exit 1; }
for c in go node docker kubectl terraform psql; do docker exec "${NAME}" bash -c "command -v ${c}" >/dev/null 2>&1 && bad "${c} already present on the 'bare' machine"; done
docker cp "${T}/pkg.tgz" "${NAME}:/home/client/pkg.tgz" >/dev/null
docker exec -u 0 "${NAME}" chown client:client /home/client/pkg.tgz
X() { docker exec -u client -w /home/client "${NAME}" bash -c "export PATH=/usr/local/go/bin:/usr/local/bin:\$PATH; $1"; }
X "tar -xzf pkg.tgz && rm pkg.tgz" && ok "unpacked ${PKG}" || { bad "unpack"; exit 1; }

echo " 2. README Install, Linux: bash scripts/install/install_prereqs_linux.sh  (10-20 min)"
X "cd ${PKG} && bash scripts/install/install_prereqs_linux.sh" 2>&1 | tee -a "${LOG}"
[[ "${PIPESTATUS[0]}" == 0 ]] && ok "installer finished with no failures" || { bad "installer reported failures"; X "tail -40 ~/dbplat-install.log" | sed 's/^/        /'; }

echo " 3. bash scripts/install/check_prereqs.sh  (a NEW login, so the docker group applies)"
X "cd ${PKG} && bash scripts/install/check_prereqs.sh" 2>&1 | tee -a "${LOG}"
[[ "${PIPESTATUS[0]}" == 0 ]] && ok "all required tools present" || bad "required tools missing"

echo " 4. the tools really work"
chk() { local n="$1"; shift; if X "$*" >>"${LOG}" 2>&1; then ok "${n}"; else bad "${n}"; fi; }
chk "Docker runs a container (hello-world)"   "docker run --rm hello-world"
chk "Docker Compose plugin"                    "docker compose version"
chk "Go 1.27"                                  "go version | grep -q go1.27"
chk "Node.js + npm"                            "node --version && npm --version"
chk "Chrome"                                   "google-chrome --version || chromium --version"
chk "kubectl"                                  "kubectl version --client"
chk "minikube"                                 "minikube version"
chk "Helm"                                     "helm version --short"
chk "Terraform"                                "terraform version"
chk "AWS CLI"                                  "aws --version"
chk "Azure CLI"                                "az version"
chk "Google Cloud CLI + GKE auth plugin"       "gcloud --version && gke-gcloud-auth-plugin --version"
chk "Ansible"                                  "ansible --version"
chk "psql"                                     "psql --version"
chk "mysql client"                             "mysql --version"
chk "mongosh"                                  "mongosh --version"
chk "installer is re-runnable (all skipped)"   "cd ${PKG} && bash scripts/install/install_prereqs_linux.sh | grep -q 'installed now: 0'"

echo " 5. save the installed machine for the next stages"
docker commit "${NAME}" "${SAVED}" >/dev/null && ok "saved as ${SAVED} (Docker data in volume ${VOL})" || bad "could not save the machine"
docker rm -f -v "${NAME}" >/dev/null 2>&1

line; echo " RESULT: ${PASS} passed, ${FAIL} failed"; line
echo " Log: ${LOG}"
[[ ${FAIL} -eq 0 ]]
