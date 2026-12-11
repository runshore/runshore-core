#!/usr/bin/env bash
# runshore-v2-customer-remove-spring-ase-20261211.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (limactl) and the Windows laptop WSL
#               (ssh runshore-laptop) by itself; the Mac's own copy is handled locally.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-customer-remove-spring-ase-20261211.sh
#
# WHAT: removes the SAP ASE / Spring Boot customer database "spring-ase" (Customer Orders) from the
#       Customer workspace on Lima, Windows and the Mac. It is a stored record in each copy's
#       shared/runtime/observe/customer-databases.json, not code.
#   Where RunShore is running (Lima, Windows): RunShore's own actions, as the Remove button would:
#     unregister from every monitoring tool it is registered with (PMM / New Relic / Splunk), then Remove
#     (record + stored password + saved discover/activity/assessment readings).
#   Where it is not running (the Mac copy: the Mac's 127.0.0.1:8080 is Lima's): the same removal done on
#     the files, with a backup of customer-databases.json.
#   1. Shows what each copy holds (read-only).   2. Asks once.   3. Removes and checks.
# The other customer databases (wordpress-mysql, django-pg, idurar-mongodb) and inhouse ones are untouched.
# The customer site itself (runshore-customer-app) is not changed. Idempotent: a copy without spring-ase is skipped.
set -u
NAME=spring-ase
VM=runshore-linux; WIN=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/customer-remove-spring-ase-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
[ -f "${MAC_REPO}/local/machines.env" ] && . "${MAC_REPO}/local/machines.env"
WUSER="${RS_WIN_USER:-root}"; WREPO="${RS_WIN_REPO:-/root/runshore-v2-containerd}"
TO() { perl -e '$SIG{ALRM}=sub{kill "TERM",$pid; exit 124}; $pid=fork; if(!$pid){exec @ARGV[1..$#ARGV]} alarm $ARGV[0]; waitpid($pid,0); exit($?>>8)' "$@"; }
clean() { tr -d '\r\000' | grep -v -e 'post-quantum' -e 'store now, decrypt' -e 'may need to be upgraded'; }

# The same script runs on each copy: $1 repo, $2 mode (api|file), $3 action (check|remove), $4 name, $5 stamp
REMOTE=$(cat <<'RS'
set -u; REPO="$1"; MODE="$2"; ACT="$3"; N="$4"; TS="$5"
cd "$REPO" 2>/dev/null || { echo "  no repo at $REPO"; exit 3; }
REG=shared/runtime/observe/customer-databases.json
API="http://127.0.0.1:8080/api/v1/observe/customer-databases"
rec() { [ -f "$REG" ] && python3 - "$REG" "$N" <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); L=d.get('databases',d) if isinstance(d,dict) else d
for r in L:
    if r.get('name')==sys.argv[2]:
        on=[t for t,v in (r.get('tools') or {}).items() if v]
        if r.get('registered') and 'pmm' not in on: on.insert(0,'pmm')
        print(r.get('engine',''), r.get('owner',''), ','.join(on) or '-'); break
PY
}
if [ "$MODE" = api ]; then
  curl -s -m 8 -o /dev/null -w '%{http_code}' "$API?workspace=customer" | grep -q 200 || MODE=file-api-down
fi
R=$(rec)
if [ "$ACT" = check ]; then
  echo "  RunShore API : $([ "$MODE" = api ] && echo running || echo "not used ($MODE)")"
  echo "  customer databases: $( [ -f "$REG" ] && python3 -c "import json;d=json.load(open('$REG'));L=d.get('databases',d) if isinstance(d,dict) else d;print(', '.join(r.get('name','?')+'('+r.get('owner','?')+')' for r in L))" || echo none)"
  if [ -n "$R" ]; then set -- $R; echo "  $N: present (engine $1, owner $2, registered with: $3)"; echo "PRESENT $MODE $3"
  else echo "  $N: not present"; echo "ABSENT $MODE -"; fi
  exit 0
fi
[ -n "$R" ] || { echo "  $N: not present: nothing to do"; exit 0; }
set -- $R; TOOLS="$3"
if [ "$MODE" = api ]; then
  for t in $(echo "$TOOLS" | tr ',' ' '); do [ "$t" = - ] && continue
    echo "  + POST $API/$N/unregister?tool=$t&workspace=customer"
    out=$(curl -s -m 600 -X POST "$API/$N/unregister?tool=$t&workspace=customer"); echo "      $(echo "$out" | head -c 300)"
  done
  echo "  + DELETE $API/$N?workspace=customer"
  out=$(curl -s -m 60 -w ' HTTP %{http_code}' -X DELETE "$API/$N?workspace=customer"); echo "      $out"
elif [ "$MODE" = file-api-down ] && [ "$TOOLS" != - ]; then
  echo "  [SKIP] $N is registered with $TOOLS here, but RunShore is not running, so it cannot be unregistered."
  echo "         Start RunShore on this machine and rerun; nothing changed here."; exit 4
else
  [ "$TOOLS" = - ] || echo "  [NOTE] the file says registered with $TOOLS; this copy has no cluster of its own, so there is nothing to unregister"
  mkdir -p "logs/customer-remove/$TS"; cp -p "$REG" "logs/customer-remove/$TS/customer-databases.json"
  echo "  backup: $REPO/logs/customer-remove/$TS/customer-databases.json"
  python3 - "$REG" "$N" <<'PY'
import json,sys,os
p,n=sys.argv[1],sys.argv[2]; d=json.load(open(p))
if isinstance(d,dict) and 'databases' in d: d['databases']=[r for r in d['databases'] if r.get('name')!=n]
else: d=[r for r in d if r.get('name')!=n]
t=p+'.tmp'; open(t,'w').write(json.dumps(d,indent=2)+'\n'); os.chmod(t,0o600); os.replace(t,p)
PY
  for f in shared/secrets/runtime/observe/$N.env shared/secrets/runtime/customer-$N.env shared/runtime/observe/discover/$N.json shared/runtime/observe/activity/$N.json shared/runtime/observe/assess/$N.json; do
    [ -e "$f" ] && rm -f "$f" && echo "  removed $f"; done
fi
[ -z "$(rec)" ] && echo "  CHECK: $N is gone from this copy" || { echo "  [FAIL] $N is still listed"; exit 1; }
RS
)
on_lima() { limactl shell ${VM} -- bash -l -s -- "$@" <<< "${REMOTE}"; }
on_win()  { local b; b=$(printf '%s\n' "${REMOTE}" | base64 | tr -d '\n')
  TO 900 ssh -o BatchMode=yes -o ConnectTimeout=15 -o ServerAliveInterval=10 "${WIN}" \
    "wsl.exe -d ${DISTRO} --user ${WUSER} --exec /bin/bash -c \"echo ${b} | base64 -d | bash -s -- $*\"" 2>&1 | clean; return ${PIPESTATUS[0]}; }
on_mac()  { bash -s -- "$@" <<< "${REMOTE}"; }

step "1. What each copy holds (read-only)"
GH=$( [ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] && limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
echo "-- Lima"; if [ -n "${GH}" ]; then out=$(on_lima "${GH}/runshore-v2-containerd" api check "${NAME}" "${TS}"); echo "${out}" | grep -v '^PRESENT\|^ABSENT'; ST_lima=$(echo "${out}" | grep -E '^(PRESENT|ABSENT)'); else echo "  VM not running: skipped"; ST_lima="SKIP"; fi
echo "-- Windows"; if TO 20 ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" hostname >/dev/null 2>&1; then out=$(on_win "${WREPO}" api check "${NAME}" "${TS}"); echo "${out}" | grep -v '^PRESENT\|^ABSENT'; ST_win=$(echo "${out}" | grep -E '^(PRESENT|ABSENT)'); else echo "  laptop not reachable (asleep or off): skipped"; ST_win="SKIP"; fi
echo "-- Mac (file only: the Mac's 127.0.0.1:8080 is Lima's RunShore)"; out=$(on_mac "${MAC_REPO}" file check "${NAME}" "${TS}"); echo "${out}" | grep -v '^PRESENT\|^ABSENT'; ST_mac=$(echo "${out}" | grep -E '^(PRESENT|ABSENT)')

TODO=""; for h in lima win mac; do case "$(eval echo \"\${ST_$h}\")" in PRESENT*) TODO="${TODO} ${h}";; esac; done
[ -n "${TODO}" ] || { step "RESULT"; echo "  ${NAME} is not in any reachable copy. Nothing to do."; for h in lima win mac; do [ "$(eval echo \"\${ST_$h}\")" = SKIP ] && echo "  [WARN] ${h} was skipped: rerun when it is reachable."; done; finish 0; }

step "2. Confirm"
for h in ${TODO}; do set -- $(eval echo "\${ST_$h}"); printf '  %-8s remove %s%s\n' "${h}" "${NAME}" "$([ "$3" != - ] && [ "$2" = api ] && echo ", after unregistering it from: $3")"; done
read -r -p "Remove ${NAME} (SAP ASE, Customer Orders) from the Customer workspace on:${TODO}? (Type y and Enter. Do not paste other commands while this waits.) " A
[ "${A}" = y ] || { echo "Stopped. Nothing changed."; finish 0; }

step "3. Remove"
rc=0
for h in ${TODO}; do echo "-- ${h}"; case ${h} in
  lima) on_lima "${GH}/runshore-v2-containerd" api remove "${NAME}" "${TS}" || rc=1;;
  win)  on_win "${WREPO}" api remove "${NAME}" "${TS}" || rc=1;;
  mac)  on_mac "${MAC_REPO}" file remove "${NAME}" "${TS}" || rc=1;;
esac; done

step "RESULT"
[ $rc -eq 0 ] && echo "  PASS. ${NAME} is no longer in the Customer workspace on:${TODO}. Reload RunShore to see it gone." || echo "  [FAIL] see above; copies that passed are done, rerun to retry the rest."
for h in lima win mac; do [ "$(eval echo \"\${ST_$h}\")" = SKIP ] && echo "  [WARN] ${h} was skipped: rerun when it is reachable."; done
echo "  Not removed (by design): the SAP ASE database and Customer Orders app on the customer site itself."
finish $rc
