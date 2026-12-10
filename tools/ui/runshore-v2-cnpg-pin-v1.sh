#!/usr/bin/env bash
# runshore-v2-cnpg-pin-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-cnpg-pin-v1.sh
#
# WHAT: step 1 of the Barman Cloud Plugin move. deploy_cnpg_operator.sh installed the newest
#       CloudNativePG on every deploy (local and cloud). From 1.32.0 that would silently break PostgreSQL
#       backups and PITR. This pins the chart to 0.29.2 (= CloudNativePG 1.30.2, what Lima runs and was
#       tested on today). One file changed. Nothing is redeployed or restarted.
#   Checks in the VM: exact-text edit, bash -n, the pinned chart exists in the Helm repo, and a Helm
#   dry run of the pinned install renders (no change to the cluster). ANY failure -> file restored.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAYLOAD="${MAC_REPO}/tools/ui/payload/cnpg-pin-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/cnpg-pin-v1-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -f "${PAYLOAD}/edits.py" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git log -1 --oneline && helm list -n cnpg-system'" || { echo "[FAIL] VM repo not found"; finish 1; }

step "1. Copy the payload into the VM"
VMP="/tmp/rs-pin1-${TS}"
run "COPYFILE_DISABLE=1 tar czf - -C '${PAYLOAD}' . 2>/dev/null | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null; find ${VMP} -type f | sort'"

step "2. Apply and check in the VM (restores the file on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
F="db-platform/postgres/deploy/kubernetes/deploy_cnpg_operator.sh"
B="${R}/logs/cnpg-pin-v1/${TS}"
run() { echo "  + $*"; "$@" 2>&1 | tail -15 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
restore() { echo "  [RESTORE] $1"; cp -p "${B}/${F}" "${R}/${F}" && echo "    restored ${F}"; echo "RESULT=FAIL"; exit 1; }
cd "${R}" || { echo "RESULT=FAIL repo"; exit 1; }
mkdir -p "${B}/$(dirname "${F}")"; cp -p "${F}" "${B}/${F}"; echo "  Backup: ${B}"
run python3 "${P}/edits.py" "${R}" || restore "edit failed"
run bash -n "${F}" || restore "bash -n failed"
V=$(grep -o 'CNPG_CHART_VERSION:-[0-9.]*' "${F}" | cut -d- -f2)
echo "  pinned chart: ${V}"
helm repo update cnpg >/dev/null 2>&1
run helm show chart cnpg/cloudnative-pg --version "${V}" || restore "chart ${V} not found in the Helm repository"
echo "  + helm upgrade --install cnpg cnpg/cloudnative-pg --version ${V} -n cnpg-system --dry-run=client (renders only)"
helm upgrade --install cnpg cnpg/cloudnative-pg --version "${V}" --namespace cnpg-system --dry-run=client >/tmp/rs-pin1-dry.txt 2>&1 \
  && grep -m1 -o 'cloudnative-pg:[0-9.]*' /tmp/rs-pin1-dry.txt | sed 's/^/      image: /' || { tail -5 /tmp/rs-pin1-dry.txt | sed 's/^/      /'; restore "helm dry run failed"; }
rm -f /tmp/rs-pin1-dry.txt
echo "  -- change"; git --no-pager diff -- "${F}" | sed 's/^/    /'
rm -rf "${P}"; echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo; echo "[FAIL] VM step failed. The file was restored. Nothing else was done."; finish 1; }

step "RESULT"
echo "  PASS. Every PostgreSQL deploy (local and cloud) now installs CloudNativePG 1.30.2. Nothing was redeployed."
echo "  Next: step 2, cert-manager and the Barman Cloud Plugin."
echo "  Not committed. Backup: VM ${R}/logs/cnpg-pin-v1/${TS}/"
finish 0
