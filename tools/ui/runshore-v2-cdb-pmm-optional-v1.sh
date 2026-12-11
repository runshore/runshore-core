#!/usr/bin/env bash
# runshore-v2-cdb-pmm-optional-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-cdb-pmm-optional-v1.sh
#
# WHY : Test on a customer (or Inhouse) database used PMM's pod for its network and login checks, so it
#       looked as if adding a database plugged it into PMM. Observability must be optional, as in DEMO.
# WHAT: MySQL, PostgreSQL and MongoDB (consistency rule; Sybase ASE has no PMM adapter):
#   1. observability/pmm/registration/remote/<engine>/customer_db.sh: Test, Discover and Activity never look
#      for PMM; they say so in one PASS line. Register, Unregister and Monitor for PMM are unchanged.
#   2. observability/lib/customer_db_where.sh: with PMM not used, the network and login checks run in a
#      non-PMM pod (CDB_EXTRA_NAMESPACES) or on RunShore's host; the PMM namespace is not searched.
#   3. CustomerDatabasesPanel.jsx: the help text no longer says Test "then registers it with PMM".
#   PMM, New Relic and Splunk stay optional: register each from the Observability column (P N S).
#   Checks in the VM: exact-text edits, bash -n on each script, npm run build. ANY failure -> files restored.
#   No restart needed: scripts are read at each run; the running UI reloads the help text by itself.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAYLOAD="${MAC_REPO}/tools/ui/payload/cdb-pmm-optional-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/cdb-pmm-optional-v1-${TS}.log"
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
VMP="/tmp/rs-cpo1-${TS}"
run "COPYFILE_DISABLE=1 tar czf - -C '${PAYLOAD}' . 2>/dev/null | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null; find ${VMP} -type f | sort'"

step "2. Apply and check in the VM (restores the files on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
B="${R}/logs/cdb-pmm-optional-v1/${TS}"
E=observability/pmm/registration/remote
SCRIPTS="${E}/mysql/customer_db.sh ${E}/postgresql/customer_db.sh ${E}/mongodb/customer_db.sh observability/lib/customer_db_where.sh"
EDITED="${SCRIPTS} ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx"
run() { echo "  + $*"; "$@" 2>&1 | tail -25 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
restore() {
  echo "  [RESTORE] $1"
  for f in ${EDITED}; do cp -p "${B}/${f}" "${R}/${f}" && echo "    restored ${f}"; done
  echo "RESULT=FAIL"; exit 1
}
cd "${R}" || { echo "RESULT=FAIL repo"; exit 1; }
echo "  Backup: ${B}"
for f in ${EDITED}; do mkdir -p "${B}/$(dirname "${f}")"; cp -p "${f}" "${B}/${f}"; done
echo "  -- exact-text edits"
run python3 "${P}/edits.py" "${R}" || restore "edits failed"
echo "  -- checks"
for f in ${SCRIPTS}; do run bash -n "${f}" || restore "bash -n ${f} failed"; done
( cd ui/frontend && run npm run build ) || restore "npm run build failed"
echo "  -- changes"
git --no-pager diff --stat -- ${EDITED} | sed 's/^/    /'
rm -rf "${P}"
echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo; echo "[FAIL] VM step failed. Files were restored. Nothing else was done."; finish 1; }

step "RESULT"
echo "  PASS. Reload RunShore (Cmd+R). Test on a customer database now uses no observability tool:"
echo "  the feed says so, and the checks run from RunShore's host. Register with PMM, New Relic or Splunk"
echo "  only from the Observability column (P N S), when you choose. Register/Monitor for PMM unchanged."
echo "  Not committed. Backup: VM ${R}/logs/cdb-pmm-optional-v1/${TS}/"
finish 0
