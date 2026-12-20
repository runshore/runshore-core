#!/usr/bin/env bash
# runshore-v2-pmm-web-access-fix-20261212.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (limactl) by itself.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-pmm-web-access-fix*.sh | head -1)"
#
# WHY : PMM's Open button gave "127.0.0.1 refused to connect" at https://127.0.0.1:18443/graph/login.
#       Two links must both be up:
#         A. inside Lima: RunShore's kubectl port-forward 127.0.0.1:18443 -> svc/monitoring-service:443
#            (observability/pmm/deploy/kubernetes/web_access.sh; the Open button starts it, but the
#            UI opens the tab even when that start fails)
#         B. Lima forwards port 18443 from the VM to the Mac (lima.yaml portForwards)
# WHAT: steps 1-3 READ-ONLY. Step 4 asks first, then runs "web_access.sh start" in Lima
#       (idempotent; starts only the port forward; stops nothing). Lima's config is NOT changed here.
set -u
VM=runshore-linux; REPO_VM=/home/linusbaptiste.guest/runshore-v2-containerd; PORT=18443
MAC_REPO="${HOME}/runshore-v2-containerd"; TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/pmm-web-access-fix-${TS}.log"; exec > >(tee "${LOG}") 2>&1
hdr() { printf '\n==== %s ====\n' "$*"; }; why() { printf '+ %s\n      # %s\n' "$1" "$2"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit 0; }
mac_probe() { curl -k -s -o /dev/null -w '%{http_code}' --max-time 8 "https://127.0.0.1:${PORT}/graph/login" 2>/dev/null; }

hdr "1. The Mac: does anything answer on 127.0.0.1:${PORT}?"
why "lsof -nP -iTCP:${PORT} -sTCP:LISTEN" "Lima's host agent listens here only while the VM side is listening"
lsof -nP -iTCP:${PORT} -sTCP:LISTEN 2>/dev/null | sed 's/^/  /' || true
why "curl -k https://127.0.0.1:${PORT}/graph/login" "200 or 30x = PMM's login page reachable from the Mac"
CODE=$(mac_probe); echo "  HTTP ${CODE:-none}"

hdr "2. Lima's config: is ${PORT} forwarded to the Mac? (link B)"
CFG="${HOME}/.lima/${VM}/lima.yaml"
why "grep -n 'guestPort' ${CFG}" "with 'guestPortRange ... ignore: true', only listed ports reach the Mac"
grep -n -E 'guestPort|hostPort|ignore' "${CFG}" 2>/dev/null | sed 's/^/  /'
if grep -Eq "guestPort:[[:space:]]*${PORT}([[:space:]]|$)" "${CFG}" 2>/dev/null; then B=yes; echo "  -> ${PORT} is forwarded"; else B=no; echo "  -> ${PORT} is NOT forwarded (needs a config change and a VM restart; not done here)"; fi

hdr "3. Inside Lima: is RunShore's PMM port forward running? (link A)"
why "bash web_access.sh status; ss -ltn sport = :${PORT}; tail web-access.log" "the tunnel the Open button relies on"
limactl shell "${VM}" -- bash -ls -- "${REPO_VM}" "${PORT}" <<'LIMA' 2>&1 | tr -d '\r' | sed 's/^/  /'
cd "$1" || exit 1
bash observability/pmm/deploy/kubernetes/web_access.sh status 2>&1 | tail -12
echo "+ ss -ltn sport = :$2"; ss -ltn "sport = :$2" 2>&1
echo "+ tail runtime/state/pmm/web-access.log"; tail -8 runtime/state/pmm/web-access.log 2>/dev/null || echo "(no log)"
LIMA
A=$(limactl shell "${VM}" -- bash -lc "ss -ltnH 'sport = :${PORT}' | grep -c ." 2>/dev/null | tr -d '\r')

hdr "4. Start the PMM port forward in Lima (only if it is down)"
if [ "${A:-0}" -gt 0 ] 2>/dev/null; then
  echo "  Already listening in Lima: nothing to start."
else
  why "limactl shell ${VM} -- bash observability/pmm/deploy/kubernetes/web_access.sh start" "the same idempotent start the Open button runs; it shows its error here if it fails"
  printf '  Start it now? [y/N] (Type y and Enter. Do not paste other commands while this waits.) '
  read -r ans </dev/tty
  if [ "${ans}" = y ]; then
    limactl shell "${VM}" -- bash -lc "cd '${REPO_VM}' && bash observability/pmm/deploy/kubernetes/web_access.sh start" 2>&1 | tr -d '\r' | tail -15 | sed 's/^/  /'
  else
    echo "  Skipped."
  fi
fi

hdr "5. Check again from the Mac"
sleep 4
CODE=$(mac_probe); echo "  curl -k https://127.0.0.1:${PORT}/graph/login -> HTTP ${CODE:-none}"

hdr "RESULT"
case "${CODE}" in
  200|30*) echo "  PASS  PMM opens from the Mac: https://127.0.0.1:${PORT}/graph/login" ;;
  *) if [ "${B}" = no ]; then echo "  FAIL  Lima does not forward ${PORT} to the Mac. Paste this back; the fix needs a VM restart, which I'll ask about first.";
     else echo "  FAIL  PMM still not reachable. Paste this back."; fi ;;
esac
finish
