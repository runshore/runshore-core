#!/usr/bin/env bash
# runshore-v2-set-monitor-password-20261212.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the laptop's customer distro (ssh runshore-laptop,
#               RunShore-Customer-Ubuntu-24.04 only, read-only there) and the Lima VM (limactl) by itself.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-set-monitor-password*.sh | head -1)" [database-name ...]
#       (default: wilco-mysql)
#
# WHY : the clipboard route kept failing (other scripts replace the clipboard with their log), so wilco-mysql
#       still holds an old 13-character password. This is the lab equivalent of "the customer gives you the
#       password": it reads the customer site's own copy and hands it straight to RunShore's Change password.
# WHAT: 1. Reads MONITOR_DB_PASSWORD from the customer site's settings file (root, read-only) and pipes it from
#          the laptop through the Mac into Lima. It is NEVER printed, written to a file, put on the clipboard
#          or passed on a command line; only its length and fingerprint (first 8 of SHA-256) are shown.
#       2. Asks, then in Lima: PUT /api/v1/observe/customer-databases/<name>/password (RunShore's own store
#          only; the customer's systems are not changed), then POST .../<name>/test, and prints the checks.
#       3. Shows the stored password's fingerprint afterwards: it must match the customer site's.
set -u
VM=runshore-linux; WIN=runshore-laptop; DISTRO=RunShore-Customer-Ubuntu-24.04
FILE=/home/baptilin/.runshore-customer/customer-wordpress.env
NAMES=("$@"); [ ${#NAMES[@]} -gt 0 ] || NAMES=(wilco-mysql)
MAC_REPO="${HOME}/runshore-v2-containerd"; TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/set-monitor-password-${TS}.log"; exec > >(tee "${LOG}") 2>&1
hdr() { printf '\n==== %s ====\n' "$*"; }; why() { printf '+ %s\n      # %s\n' "$1" "$2"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
pw_from_laptop() {  # prints the password on stdout ONLY into a pipe; never to the terminal
  ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" "wsl.exe -d ${DISTRO} -u root -- grep MONITOR_DB_PASSWORD= ${FILE}" 2>/dev/null \
    | tr -d '\r' | sed -E "s/^MONITOR_DB_PASSWORD=//; s/^[\"']//; s/[\"']$//" | head -1
}

hdr "1. The customer site's password (fingerprint only)"
why "ssh ${WIN} wsl -d ${DISTRO} -u root -- grep MONITOR_DB_PASSWORD= ${FILE}" "read-only; the value goes into a pipe, never to the screen"
FP=$(pw_from_laptop | tr -d '\n' | { IFS= read -r p; printf '%s %s' "$(printf %s "$p" | shasum -a 256 | cut -c1-8)" "${#p}"; })
echo "  customer site: fingerprint ${FP% *}  length ${FP#* }"
[ "${FP#* }" -gt 0 ] 2>/dev/null || { echo "[FAIL] could not read the password on the laptop (is it awake?). Nothing changed."; finish 1; }

hdr "2. Store it in RunShore for: ${NAMES[*]}"
echo "For each: PUT .../customer-databases/<name>/password (RunShore only), then Test."
read -r -p "Store the customer's password in RunShore for ${NAMES[*]}? (Type y and Enter. Do not paste other commands while this waits.) " A </dev/tty
[ "${A}" = y ] || { echo "  Nothing changed."; finish 0; }
# the Lima part goes in as a file first (stdin then carries only the password)
limactl shell "${VM}" -- bash -c "cat > /tmp/rs-setpw-${TS}.sh" <<'LIMA'
IFS= read -r PW; [ -n "$PW" ] || { echo "  [FAIL] no password arrived"; exit 3; }
API=http://127.0.0.1:8080/api/v1/observe/customer-databases
show() { python3 -c "import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: print(\"    (no JSON answer)\"); sys.exit()
m=d.get(\"message\") or d.get(\"error\") or \"\"
m and print(\"    \"+m)
for c in d.get(\"checks\") or []: print(\"    %-5s %s\" % (c.get(\"status\",\"\"), c.get(\"text\",\"\")))" "$1"; }
for n in "$@"; do
  echo "  + PUT ${API}/${n}/password   (body built in python from stdin; not shown)"
  code=$(PW="$PW" python3 -c "import json,os; print(json.dumps({\"password\": os.environ[\"PW\"]}))" \
    | curl -s -o /tmp/rs-setpw.json -w "%{http_code}" -X PUT -H "Content-Type: application/json" --data-binary @- "${API}/${n}/password")
  echo "    HTTP ${code}"; show /tmp/rs-setpw.json
  [ "$code" = 404 ] && echo "    (404: the backend has no Change password yet: rerun runshore-v2-cdb-password-v1 and answer y to restart)"
  [ "$code" = 200 ] || continue
  echo "  + POST ${API}/${n}/test"
  curl -s -o /tmp/rs-setpw.json -X POST "${API}/${n}/test"; show /tmp/rs-setpw.json
done
rm -f /tmp/rs-setpw.json; unset PW
LIMA
pw_from_laptop | limactl shell "${VM}" -- bash "/tmp/rs-setpw-${TS}.sh" "${NAMES[@]}" 2>&1 | tr -d '\r'
limactl shell "${VM}" -- rm -f "/tmp/rs-setpw-${TS}.sh"

hdr "3. Stored password afterwards (fingerprint only; must be ${FP% *})"
for n in "${NAMES[@]}"; do
limactl shell "${VM}" -- bash -s -- "$n" <<'LIMA3' 2>&1 | tr -d '\r'
cd ~/runshore-v2-containerd || exit 1
f="shared/secrets/runtime/observe/$1.env"
v=$(grep -h "^CUSTOMER_DB_PASS_B64=" "$f" 2>/dev/null | tail -1 | cut -d= -f2- | base64 -d 2>/dev/null)
printf "  %-16s fingerprint %s  length %s\n" "$1" "$(printf %s "$v" | sha256sum | cut -c1-8)" "${#v}"; unset v
LIMA3
done
finish 0
