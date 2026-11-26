#!/usr/bin/env bash
###############################################################################
# scripts/release/install_test.sh [vX.Y.Z | --worktree] [--no-setup]
# Installs the platform the way a new user would, on this Mac, and checks it.
#   vX.Y.Z      from ~/platform-releases/vX.Y.Z/ (default: newest tag)
#   --worktree  from the current repo files (incl. uncommitted edits) -- used
#               to test a fix before committing it
#   1. prerequisites (the copy's own scripts/install/check_prereqs.sh)
#   2. pauses YOUR running platform, remembers your kubectl context
#   3. puts a fresh copy in ~/install-test/ (no node_modules, no secrets)
#   4. starts it exactly as the README says (manage-stack.sh full) -- no help
#      from this test -- and checks API, proxy and UI run from the copy
#   5. runs setup from the copy so you can watch it (press Q to leave)
#   6. ALWAYS: stops the copy, restores kubectl context, restarts your platform
# Nothing is deployed. Exit 0 only when every check passed.
###############################################################################
set -uo pipefail
REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "[FAIL] run inside the repo"; exit 2; }
MODE="${1:-$(git -C "${REPO}" tag -l 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -1)}"
SETUP=1; [[ "${2:-}" == --no-setup || "${1:-}" == --no-setup ]] && SETUP=0
[[ "${MODE}" == --no-setup ]] && MODE="$(git -C "${REPO}" tag -l 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -1)"
DEST="${HOME}/install-test"; mkdir -p "${DEST}"
if [[ "${MODE}" == --worktree ]]; then NAME="worktree-$(git -C "${REPO}" rev-parse --short HEAD)"
else NAME="database-assessment-platform-${MODE}"; TB="${HOME}/platform-releases/${MODE}/${NAME}.tar.gz"
     [[ -f "${TB}" ]] || { echo "[FAIL] ${TB} not found"; exit 1; }; fi
APP="${DEST}/${NAME}"
LOG="${DEST}/install-test-$(date +%Y%m%d-%H%M%S).log"
PASS=0; FAIL=0
ok()   { echo "  PASS  $*"; PASS=$((PASS+1)); }
bad()  { echo "  FAIL  $*"; FAIL=$((FAIL+1)); }
line() { echo "=================================================="; }

line; echo " INSTALL TEST -- ${NAME}"; line
KCTX="$(kubectl config current-context 2>/dev/null || true)"
RESTORED=0
restore_mine() {
    [[ ${RESTORED} -eq 1 ]] && return; RESTORED=1
    echo; line; echo " 6. put your platform back"; line
    [[ -d "${APP}" ]] && ( cd "${APP}" && bash scripts/runtime/manage-stack.sh stop ) >>"${LOG}" 2>&1 && echo "  copy stopped"
    if [[ -n "${KCTX}" && "$(kubectl config current-context 2>/dev/null)" != "${KCTX}" ]]; then
        kubectl config use-context "${KCTX}" >/dev/null 2>&1 && echo "  kubectl context put back to ${KCTX}"
    fi
    ( cd "${REPO}" && bash scripts/runtime/manage-stack.sh start ) >>"${LOG}" 2>&1
    sleep 5
    if curl -s -o /dev/null -m 5 http://localhost:8080/; then echo "  your platform is running again (from ${REPO})"
    else echo "  WARN  your platform did not answer on 8080 yet -- run: cd ${REPO} && bash scripts/runtime/manage-stack.sh"; fi
}

echo " 1. fresh copy in ${APP}"
if [[ -d "${APP}" ]]; then OLD="${DEST}/previous-$(date +%H%M%S)-${NAME}"; mv "${APP}" "${OLD}"; echo "  older copy moved to ${OLD}"; fi
if [[ "${MODE}" == --worktree ]]; then
    mkdir -p "${APP}"
    ( cd "${REPO}" && git ls-files -co --exclude-standard -z | tar --null -T - -cf - ) | tar -xf - -C "${APP}" \
        && ok "copied the repo files (incl. uncommitted edits; no node_modules, no ignored files)" || { bad "copy failed"; exit 1; }
else
    ( cd "$(dirname "${TB}")" && shasum -a 256 -c "$(basename "${TB}").sha256" >/dev/null 2>&1 ) && ok "checksum matches" || { bad "checksum mismatch"; exit 1; }
    tar -xzf "${TB}" -C "${DEST}" && ok "unpacked" || { bad "unpack failed"; exit 1; }
fi
[[ ! -d "${APP}/ui/frontend/node_modules" ]] && ok "copy starts without node_modules (like a new user)"

echo " 2. prerequisites"
if [[ -f "${APP}/scripts/install/check_prereqs.sh" ]]; then
    bash "${APP}/scripts/install/check_prereqs.sh" && ok "all required tools present" || bad "required tools missing"
else bad "scripts/install/check_prereqs.sh not in this version"; fi

echo " 3. pause your platform"
trap restore_mine EXIT
trap 'echo; echo "  interrupted"; exit 130' INT TERM
( cd "${REPO}" && bash scripts/runtime/manage-stack.sh stop ) >>"${LOG}" 2>&1 && echo "  your platform stopped (it comes back at the end)"

echo " 4. start the copy as the README says: bash scripts/runtime/manage-stack.sh full"
cd "${APP}"
if bash scripts/runtime/manage-stack.sh full >>"${LOG}" 2>&1; then ok "manage-stack.sh full worked on a fresh copy"
else bad "manage-stack.sh full failed -- last lines:"; tail -10 "${LOG}" | sed 's/^/        /'; exit 1; fi
grep -q '\[SETUP\] installing npm packages' "${LOG}" && ok "npm packages were installed automatically on first run"
ui=000
for i in $(seq 1 20); do
    ui="$(curl -s -o /dev/null -w '%{http_code}' -m 5 http://localhost:5173/ 2>/dev/null || true)"
    [[ "${ui}" == 200 ]] && break; sleep 3
done
for spec in "8080:API" "9999:proxy" "5173:UI"; do
    p="${spec%%:*}"; n="${spec#*:}"
    pid="$(lsof -ti :"${p}" -sTCP:LISTEN 2>/dev/null | head -1)"
    if [[ -z "${pid}" ]]; then bad "${n} (:${p}) not listening"; continue; fi
    cwd="$(lsof -a -p "${pid}" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)"
    case "${cwd}" in "${APP}"*) ok "${n} (:${p}) runs from the copy";; *) bad "${n} (:${p}) runs from ${cwd} -- not the copy";; esac
done
code="$(curl -s -o /dev/null -w '%{http_code}' -m 10 'http://localhost:8080/api/v1/admin/credentials?scope=docker')"
[[ "${code}" == 200 ]] && ok "API answers (HTTP 200)" || bad "API answered HTTP ${code}"
n_set="$(curl -s -m 10 'http://localhost:8080/api/v1/admin/credentials?scope=docker' | grep -o '"configured":true' | wc -l | tr -d ' ')"
[[ "${n_set}" == 0 ]] && ok "fresh install has no credentials" || bad "${n_set} credential(s) configured on a fresh install"
[[ "${ui}" == 200 ]] && ok "UI loads at http://localhost:5173" || bad "UI answered HTTP ${ui}"

if [[ ${SETUP} -eq 1 ]]; then
    echo " 5. setup from the copy -- watch it, press Q to leave"
    echo "    (open http://localhost:5173 in Chrome too if you want to look around)"
    echo " (Press Enter to start setup.)"; read -r _ </dev/tty || true
    ( cd "${APP}" && bash setup/setup.sh ) </dev/tty && ok "setup ran and exited cleanly" || bad "setup exited with an error"
fi

echo; line; echo " RESULT: ${PASS} passed, ${FAIL} failed"; line
echo " Log: ${LOG}"
[[ ${FAIL} -eq 0 ]] && exit 0 || exit 1
