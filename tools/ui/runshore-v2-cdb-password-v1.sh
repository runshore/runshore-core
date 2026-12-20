#!/usr/bin/env bash
# runshore-v2-cdb-password-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-cdb-password-v1*.sh | head -1)"
#
# WHY : 12 Dec: wilco-mysql kept failing "Access denied" after Edit, because Edit's empty password field kept
#       the old password and nothing tested the change. The customer's account is the source of truth for its
#       password; when the customer changes it, the operator types the new one into RunShore.
# WHAT (Customer and Inhouse, all engines):
#   1. Actions > Change password: one field, empty refused, allowed while registered. Stored in RunShore only
#      (shared/secrets/runtime/observe/<name>.env, mode 600); the customer's systems are never changed.
#   2. Test runs straight after it, and after Save on Add or Edit, so a wrong address or password shows at once.
#   3. If Test passes, the tools the database is registered with (PMM, New Relic, Splunk) are registered again
#      so they use the new password too (ticked by default; can be unticked).
#   4. Databases on the same server with the same account are offered the same password (e.g. wilco-mysql and
#      wordpress-mysql: both 192.168.0.120:3307, runshore_monitor).
#   5. A refused login now says: the customer may have changed the password: Actions > Change password.
#   Backend: PUT /api/v1/observe/customer-databases/<name>/password (new file + test).
#   Checks in the VM: exact-text edits, bash -n, gofmt, go vet, go test, go build, npm run build. ANY failure ->
#   files restored, new files removed. Then asks before rebuilding the backend and restarting RunShore.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="${HOME}/runshore-v2-containerd"
PAYLOAD="${MAC_REPO}/tools/ui/payload/cdb-password-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/cdb-password-v1-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -f "${PAYLOAD}/edits.py" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git rev-parse --abbrev-ref HEAD && git log -1 --oneline'" || { echo "[FAIL] VM repo not found"; finish 1; }

step "1. Copy the payload into the VM"
VMP="/tmp/rs-cpw1-${TS}"
run "COPYFILE_DISABLE=1 tar czf - -C '${PAYLOAD}' . 2>/dev/null | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null; find ${VMP} -type f | sort'"

step "2. Apply and check in the VM (restores the files on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
B="${R}/logs/cdb-password-v1/${TS}"
GO="ui/backend/routes/observe_customer_databases.go"
OB=observability/pmm/registration/remote
SH="${OB}/mysql/customer_db.sh ${OB}/postgresql/customer_db.sh ${OB}/mongodb/customer_db.sh ${OB}/sybase/customer_db.sh"
EDITED="${GO} ${SH} ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx ui/frontend/src/components/observe/observeApi.js"
NEW="ui/backend/routes/observe_customer_databases_password.go ui/backend/routes/observe_customer_databases_password_test.go"
run() { echo "  + $*"; "$@" 2>&1 | tail -25 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
restore() {
  echo "  [RESTORE] $1"
  for f in ${EDITED}; do cp -p "${B}/${f}" "${R}/${f}" && echo "    restored ${f}"; done
  for n in ${NEW}; do [ -f "${B}/.new-$(basename "$n")" ] && rm -f "${R}/${n}" && echo "    removed new ${n}"; done
  echo "RESULT=FAIL"; exit 1
}
cd "${R}" || { echo "RESULT=FAIL repo"; exit 1; }
echo "  Backup: ${B}"
for f in ${EDITED}; do mkdir -p "${B}/$(dirname "${f}")"; cp -p "${f}" "${B}/${f}"; done
for n in ${NEW}; do [ -f "${n}" ] || : > "${B}/.new-$(basename "$n")"; done
echo "  -- exact-text edits"
run python3 "${P}/edits.py" "${R}" "${P}" || restore "edits failed"
for f in ${SH}; do bash -n "$f" || restore "bash -n ${f}"; done; echo "  + bash -n (4 engine scripts): OK"
echo "  -- checks"
BAD=$(gofmt -l ${GO} ${NEW}); [ -z "${BAD}" ] || { echo "    gofmt: ${BAD}"; restore "gofmt"; }
echo "  + gofmt -l: clean"
( cd ui/backend && run go vet ./routes/ ) || restore "go vet failed"
( cd ui/backend && run go test -count=1 -run 'CustomerDB|DBPermissions|DemoDatabases|Workspace' ./routes/ ) || restore "go test failed"
( cd ui/backend && run go build -o /tmp/rs-cpw1-build-check . ) || restore "go build failed"; rm -f /tmp/rs-cpw1-build-check
( cd ui/frontend && run npm run build ) || restore "npm run build failed"
echo "  -- changes"
git --no-pager diff --stat -- ${EDITED} | sed 's/^/    /'; git status --short -- ${NEW} | sed 's/^/    /'
rm -rf "${P}"; echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo; echo "[FAIL] VM step failed. Files were restored. Nothing else was done."; finish 1; }

step "3. Rebuild the backend and restart RunShore in the VM"
echo "The backend binary is rebuilt (old one kept as .bak-${TS}) and runshore-stack.service restarts."
echo "RunShore is unavailable for about 30 seconds."
read -r -p "Rebuild and restart now? (Type y and Enter. Do not paste other commands while this waits.) " A
if [ "${A}" = "y" ]; then
  limactl shell ${VM} -- bash -l -s -- "${R}" "${TS}" <<'VMRESTART'
set -u
R="$1"; TS="$2"; cd "$R/ui/backend" || exit 1
run() { echo "  + $*"; "$@" 2>&1 | tail -10 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
run go build -o database-assessment-platform.new . || { echo "  [FAIL] build failed, running binary unchanged"; exit 1; }
[ -f database-assessment-platform ] && run cp -p database-assessment-platform "database-assessment-platform.bak-${TS}"
run mv database-assessment-platform.new database-assessment-platform
run sudo -n systemctl restart runshore-stack.service || exit 1
for i in $(seq 1 30); do
  b=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:8080/ 2>/dev/null)
  u=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:5173/ 2>/dev/null)
  [ "$u" = 200 ] && [ "$b" != 000 ] && break; sleep 2
done
echo "  backend :8080 -> HTTP ${b}   UI :5173 -> HTTP ${u}"
VMRESTART
else
  echo "  Skipped. Change password works after the next backend restart (Restart App)."
fi

step "RESULT"
echo "  PASS. Reload RunShore (Cmd+R). Customer or Inhouse > Databases > Actions > Change password."
echo "  For wilco-mysql: paste the password (length 48), tick 'Also update wordpress-mysql' if offered, Save and test."
echo "  Not committed. Backup: VM ${R}/logs/cdb-password-v1/${TS}/"
finish 0
