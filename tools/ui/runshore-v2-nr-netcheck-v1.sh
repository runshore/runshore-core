#!/usr/bin/env bash
# runshore-v2-nr-netcheck-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-nr-netcheck-v1*.sh | head -1)"
#
# WHY : Test / Register New Relic for wilco-mysql said "New Relic's pods cannot reach 192.168.0.120:3307",
#       yet the same probe run by hand at 05:41 answered open (exit=0). The check probed from the first New
#       Relic pod by name: the control-plane pod (host network; 410 restarts in 44 h on K3s). When its exec
#       failed, the empty answer was read as "cannot reach", and Register stopped.
# WHAT: observability/newrelic/registration/remote/lib/nr_customer.sh, nr_net_check (all engines share it):
#       probe from the kubelet DaemonSet pod (it runs the database integrations), try each container, retry once;
#       "closed" = FAIL, a check that could not run = WARN. Checks: exact-text edit, bash -n; any failure restores
#       the file. No backend rebuild (shell only). Then a READ-ONLY proof: Test New Relic for wilco-mysql, twice.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="${HOME}/runshore-v2-containerd"
PAYLOAD="${MAC_REPO}/tools/ui/payload/nr-netcheck-v1"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/nr-netcheck-v1-${TS}.log"; exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -f "${PAYLOAD}/edits.py" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
R="$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')/runshore-v2-containerd"
echo "+ limactl shell ${VM} -- git -C ${R} log -1 --oneline"; limactl shell ${VM} -- git -C "${R}" log -1 --oneline

step "1. Copy the payload into the VM"
VMP="/tmp/rs-nrn1-${TS}"
echo "+ tar (payload) | limactl shell ${VM} -- tar xzf - -C ${VMP}"
COPYFILE_DISABLE=1 tar czf - -C "${PAYLOAD}" . 2>/dev/null | limactl shell ${VM} -- bash -c "mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null"

step "2. Apply and check in the VM (restores the file on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"; cd "$R" || { echo "RESULT=FAIL repo"; exit 1; }
F=observability/newrelic/registration/remote/lib/nr_customer.sh
B="logs/nr-netcheck-v1/${TS}"; mkdir -p "$B/$(dirname "$F")"; cp -p "$F" "$B/$F"; echo "  Backup: ${R}/${B}"
restore() { echo "  [RESTORE] $1"; cp -p "$B/$F" "$F"; echo "RESULT=FAIL"; exit 1; }
echo "  + python3 edits.py ${R}"; python3 "$P/edits.py" "$R" || restore "edit failed"
echo "  + bash -n $F"; bash -n "$F" || restore "bash -n"
for e in mysql postgresql mongodb sybase; do bash -n "observability/newrelic/registration/remote/$e/customer_db.sh" || restore "bash -n $e"; done
echo "  + bash -n (4 engine scripts): OK"
git --no-pager diff --stat -- "$F" | sed 's/^/    /'
rm -rf "$P"; echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo "[FAIL] VM step failed. The file was restored."; finish 1; }

step "3. Proof (read-only): Test New Relic for wilco-mysql, twice"
limactl shell ${VM} -- bash -s <<'VMPROOF'
API=http://127.0.0.1:8080/api/v1/observe/customer-databases
for i in 1 2; do
  echo "  + POST ${API}/wilco-mysql/test?tool=newrelic   (run $i)"
  curl -s --max-time 120 -X POST "${API}/wilco-mysql/test?tool=newrelic" | python3 -c '
import json,sys
try: d=json.load(sys.stdin)
except Exception: print("    (no JSON answer)"); sys.exit()
print("    " + (d.get("message") or d.get("error") or ""))
for c in d.get("checks") or []: print("    %-5s %s" % (c.get("status",""), c.get("text","")))'
  [ $i = 1 ] && sleep 5
done
VMPROOF

step "RESULT"
echo "  Applied. If both runs show 'reach 192.168.0.120:3307', Register New Relic from the Registration panel."
echo "  Not committed. Backup: VM ${R}/logs/nr-netcheck-v1/${TS}/"
finish 0
