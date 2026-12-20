#!/usr/bin/env bash
# runshore-v2-cdb-appurl-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-cdb-appurl-v1.sh
#
# WHY : open both the customer's application and the observability tools from RunShore. The tools already
#       open from Connect (PMM, New Relic, Splunk) and Monitor in every workspace; the application needs a URL,
#       which only the customer can give.
# WHAT: an optional "Application URL" on each database record (all workspaces, all engines):
#   1. Backend: field appUrl (stored with the record, no secret), checked: http:// or https:// with a host,
#      up to 300 characters, no user name or password in it. Add and Edit take it.
#   2. Add database / Edit: a new "Application URL (optional)" field.
#   3. Table: an App button next to Info opens the URL in a new tab; Info lists it. RunShore never calls it.
#   Checks in the VM: exact-text edits, gofmt, go vet, go test (customer database tests + new test), go build,
#   npm run build. ANY failure -> files restored, new test removed. Then asks before rebuilding the backend
#   and restarting RunShore (about 30 seconds).
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAYLOAD="${MAC_REPO}/tools/ui/payload/cdb-appurl-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/cdb-appurl-v1-${TS}.log"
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
VMP="/tmp/rs-cau1-${TS}"
run "COPYFILE_DISABLE=1 tar czf - -C '${PAYLOAD}' . 2>/dev/null | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null; find ${VMP} -type f | sort'"

step "2. Apply and check in the VM (restores the files on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
B="${R}/logs/cdb-appurl-v1/${TS}"
GO="ui/backend/routes/observe_customer_databases_store.go ui/backend/routes/observe_customer_databases.go"
EDITED="${GO} ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx"
NEW="ui/backend/routes/observe_customer_databases_appurl_test.go"
run() { echo "  + $*"; "$@" 2>&1 | tail -25 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
restore() {
  echo "  [RESTORE] $1"
  for f in ${EDITED}; do cp -p "${B}/${f}" "${R}/${f}" && echo "    restored ${f}"; done
  [ -f "${B}/.new" ] && rm -f "${R}/${NEW}" && echo "    removed new ${NEW}"
  echo "RESULT=FAIL"; exit 1
}
cd "${R}" || { echo "RESULT=FAIL repo"; exit 1; }
echo "  Backup: ${B}"
for f in ${EDITED}; do mkdir -p "${B}/$(dirname "${f}")"; cp -p "${f}" "${B}/${f}"; done
[ -f "${NEW}" ] || : > "${B}/.new"
echo "  -- exact-text edits"
run python3 "${P}/edits.py" "${R}" || restore "edits failed"
cp "${P}/${NEW}" "${NEW}" && echo "    OK    ${NEW} (new test)"
echo "  -- checks"
BAD=$(gofmt -l ${GO} ${NEW}); [ -z "${BAD}" ] || { echo "    gofmt: ${BAD}"; restore "gofmt"; }
echo "  + gofmt -l: clean"
( cd ui/backend && run go vet ./routes/ ) || restore "go vet failed"
( cd ui/backend && run go test -count=1 -run 'CustomerDB|DBPermissions|DemoDatabases' ./routes/ ) || restore "go test failed"
( cd ui/backend && run go build -o /tmp/rs-cau1-build-check . ) || restore "go build failed"; rm -f /tmp/rs-cau1-build-check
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
  echo "  Skipped. The new field saves only after the next backend restart (Restart App)."
fi

step "RESULT"
echo "  PASS. Reload RunShore (Cmd+R). Add database / Edit has 'Application URL (optional)'; a saved URL shows an"
echo "  App button next to Info. PMM, New Relic and Splunk open from Connect (top bar) and Monitor, as before."
echo "  Not committed. Backup: VM ${R}/logs/cdb-appurl-v1/${TS}/"
finish 0
