#!/usr/bin/env bash
# runshore-v2-cloudwatch-off-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-cloudwatch-off-v1.sh
#
# WHAT: CloudWatch is left out until MariaDB on Amazon RDS (decision 10 Dec 2026), but the app still
#       offered it in "Choose observability" and Ask AI called it "AWS-only and experimental".
#   1. ObservabilityOperationsPanel.jsx: the one observability panel (used in every workspace) offers
#      PMM, New Relic and Splunk only.
#   2. ui/backend/ai/platform_facts.go: Ask AI says CloudWatch is not offered yet.
#   The CloudWatch code under observability/cloudwatch stays in git, untouched, for later.
#   Checks in the VM: exact-text edits, gofmt, go vet + go test ./ai/, go build, npm run build.
#   ANY failure -> files restored. Then asks before rebuilding the backend and restarting RunShore
#   (needed for the Ask AI text; the panel change shows after a page reload).
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAYLOAD="${MAC_REPO}/tools/ui/payload/cloudwatch-off-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/cloudwatch-off-v1-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -f "${PAYLOAD}/edits.py" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"'); R="${GH}/runshore-v2-containerd"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git log -1 --oneline'" || { echo "[FAIL] VM repo not found"; finish 1; }

step "1. Copy the payload into the VM"
VMP="/tmp/rs-cw1-${TS}"
run "COPYFILE_DISABLE=1 tar czf - -C '${PAYLOAD}' . 2>/dev/null | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null; find ${VMP} -type f | sort'"

step "2. Apply and check in the VM (restores the files on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
B="${R}/logs/cloudwatch-off-v1/${TS}"
EDITED="ui/frontend/src/components/ObservabilityOperationsPanel.jsx ui/backend/ai/platform_facts.go"
run() { echo "  + $*"; "$@" 2>&1 | tail -20 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
restore() { echo "  [RESTORE] $1"; for f in ${EDITED}; do cp -p "${B}/${f}" "${R}/${f}" && echo "    restored ${f}"; done; echo "RESULT=FAIL"; exit 1; }
cd "${R}" || { echo "RESULT=FAIL repo"; exit 1; }
echo "  Backup: ${B}"; for f in ${EDITED}; do mkdir -p "${B}/$(dirname "${f}")"; cp -p "${f}" "${B}/${f}"; done
run python3 "${P}/edits.py" "${R}" || restore "edits failed"
run gofmt -l ui/backend/ai/platform_facts.go
[ -z "$(gofmt -l ui/backend/ai/platform_facts.go)" ] || restore "gofmt"
( cd ui/backend && run go vet ./ai/ ) || restore "go vet failed"
( cd ui/backend && run go test -count=1 ./ai/ ) || restore "go test failed"
( cd ui/backend && run go build -o /tmp/rs-cw1-build-check . ) || restore "go build failed"; rm -f /tmp/rs-cw1-build-check
( cd ui/frontend && run npm run build ) || restore "npm run build failed"
echo "  -- changes"; git --no-pager diff -- ${EDITED} | grep -E '^[-+][^-+]' | sed 's/^/    /'
echo "  -- CloudWatch still offered anywhere in the UI? (should list nothing)"
grep -rn '"CLOUDWATCH"' ui/frontend/src | grep -v displayText.js | sed 's/^/    /' || true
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
  echo "  Skipped. The panel change shows after a page reload; Ask AI's text after the next restart."
fi

step "RESULT"
echo "  PASS. Reload RunShore: Choose observability lists PMM, New Relic and Splunk in every workspace."
echo "  Not committed. Backup: VM ${R}/logs/cloudwatch-off-v1/${TS}/"
finish 0
