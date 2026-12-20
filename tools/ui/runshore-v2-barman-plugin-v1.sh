#!/usr/bin/env bash
# runshore-v2-barman-plugin-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-barman-plugin-v1.sh
#
# WHAT: step 2 of the Barman Cloud Plugin move.
#   1. New db-platform/postgres/deploy/kubernetes/deploy_barman_cloud_plugin.sh: installs cert-manager
#      (chart v1.20.2) and the Barman Cloud Plugin (chart 0.9.0 = plugin v0.16.0), both pinned.
#   2. deploy_cnpg_operator.sh calls it after the operator, so every PostgreSQL deploy (local and
#      AWS, Azure, GCP) gets the same components.
#   3. destroy-all.sh removes the plugin with the operator (cert-manager is kept: cluster-wide service).
#   Checks in the VM: exact-text edits, bash -n, both pinned charts exist. ANY failure -> files restored.
#   Then asks before installing the two components in Lima now. The running PostgreSQL cluster is
#   not changed: it keeps its current backups until step 3 moves it to the plugin.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAYLOAD="${MAC_REPO}/tools/ui/payload/barman-plugin-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/barman-plugin-v1-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -f "${PAYLOAD}/edits.py" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git log -1 --oneline && grep -c runshore-cnpg-pin-v1 db-platform/postgres/deploy/kubernetes/deploy_cnpg_operator.sh'" \
  || { echo "[FAIL] step 1 (cnpg pin) is not in the VM repo: run runshore-v2-cnpg-pin-v1.sh first"; finish 1; }

step "1. Copy the payload into the VM"
VMP="/tmp/rs-bp1-${TS}"
run "COPYFILE_DISABLE=1 tar czf - -C '${PAYLOAD}' . 2>/dev/null | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null; find ${VMP} -type f | sort'"

step "2. Apply and check in the VM (restores the files on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"; K="db-platform/postgres/deploy/kubernetes"
B="${R}/logs/barman-plugin-v1/${TS}"
EDITED="${K}/deploy_cnpg_operator.sh ${K}/destroy-all.sh"; NEW="${K}/deploy_barman_cloud_plugin.sh"
run() { echo "  + $*"; "$@" 2>&1 | tail -12 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
restore() {
  echo "  [RESTORE] $1"
  for f in ${EDITED} ${NEW}; do
    if [ -f "${B}/${f}" ]; then cp -p "${B}/${f}" "${R}/${f}"; echo "    restored ${f}"
    elif [ -f "${B}/.new/${f//\//_}" ]; then rm -f "${R}/${f}"; echo "    removed new ${f}"; fi
  done
  echo "RESULT=FAIL"; exit 1
}
cd "${R}" || { echo "RESULT=FAIL repo"; exit 1; }
mkdir -p "${B}/.new"; echo "  Backup: ${B}"
for f in ${EDITED} ${NEW}; do
  if [ -f "${f}" ]; then mkdir -p "${B}/$(dirname "${f}")"; cp -p "${f}" "${B}/${f}"; else : > "${B}/.new/${f//\//_}"; fi
done
if [ -f "${NEW}" ] && cmp -s "${P}/${NEW}" "${NEW}"; then echo "  SKIP  ${NEW} (identical)"; else cp "${P}/${NEW}" "${NEW}" && chmod 755 "${NEW}" && echo "  OK    ${NEW}"; fi
run python3 "${P}/edits.py" "${R}" || restore "edits failed"
for f in ${EDITED} ${NEW}; do run bash -n "${f}" || restore "bash -n failed: ${f}"; done
CM=$(grep -o 'CERT_MANAGER_CHART_VERSION:-[^}]*' "${NEW}" | cut -d- -f2); BP=$(grep -o 'BARMAN_PLUGIN_CHART_VERSION:-[^}]*' "${NEW}" | cut -d- -f2)
helm repo add jetstack https://charts.jetstack.io >/dev/null 2>&1 || true; helm repo update jetstack cnpg >/dev/null 2>&1
echo "  + helm show chart jetstack/cert-manager --version ${CM}"
helm show chart jetstack/cert-manager --version "${CM}" >/dev/null 2>&1 && echo "      found" || { helm search repo jetstack/cert-manager --versions | head -5 | sed 's/^/      /'; restore "cert-manager chart ${CM} not found (available versions above)"; }
echo "  + helm show chart cnpg/plugin-barman-cloud --version ${BP}"
helm show chart cnpg/plugin-barman-cloud --version "${BP}" >/dev/null 2>&1 && echo "      found" || { helm search repo cnpg/plugin-barman-cloud --versions | head -5 | sed 's/^/      /'; restore "plugin chart ${BP} not found (available versions above)"; }
echo "  -- changes"; git --no-pager diff --stat -- ${EDITED} | sed 's/^/    /'; git status --short -- ${NEW} | sed 's/^/    /'
rm -rf "${P}"; echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo; echo "[FAIL] VM step failed. Files were restored. Nothing was installed."; finish 1; }

step "3. Install cert-manager and the Barman Cloud Plugin in Lima"
echo "Adds two Helm releases: cert-manager (namespace cert-manager, 3 small pods) and barman-cloud"
echo "(namespace cnpg-system, 1 pod). The PostgreSQL cluster and its backups are not changed."
read -r -p "Install them now? (Type y and Enter. Do not paste other commands while this waits.) " A
if [ "${A}" != "y" ]; then echo "  Skipped. The next PostgreSQL deploy installs them."; finish 0; fi
limactl shell ${VM} -- bash -l -s -- "${R}" <<'VMINSTALL'
set -u; R="$1"; cd "$R" || exit 1
echo "+ bash db-platform/postgres/deploy/kubernetes/deploy_barman_cloud_plugin.sh"
bash db-platform/postgres/deploy/kubernetes/deploy_barman_cloud_plugin.sh 2>&1 | sed 's/^/  /'; rc=${PIPESTATUS[0]}
echo; echo "+ helm list -n cert-manager; helm list -n cnpg-system"; helm list -n cert-manager | sed 's/^/  /'; helm list -n cnpg-system | sed 's/^/  /'
echo "+ PostgreSQL cluster, unchanged:"; kubectl -n postgres get cluster | sed 's/^/  /'
echo "+ backup method still in use: $(kubectl -n postgres get cluster platform-postgres -o jsonpath='{.spec.backup.barmanObjectStore.destinationPath}')"
exit $rc
VMINSTALL
[ $? -eq 0 ] || { echo; echo "[FAIL] install did not complete; see above. The repo change is in place; nothing else changed."; finish 1; }

step "RESULT"
echo "  PASS. cert-manager and the Barman Cloud Plugin run in Lima; every PostgreSQL deploy now installs them."
echo "  The PostgreSQL cluster still backs up the old way. Next: step 3 moves it to the plugin."
echo "  Not committed. Backup: VM ${R}/logs/barman-plugin-v1/${TS}/"
finish 0
