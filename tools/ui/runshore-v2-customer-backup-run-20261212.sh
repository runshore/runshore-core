#!/usr/bin/env bash
# runshore-v2-customer-backup-run-20261212.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the laptop's customer distro (ssh runshore-laptop,
#               RunShore-Customer-Ubuntu-24.04 only, read-only there) and the Lima VM (limactl) by itself.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-customer-backup-run*.sh | head -1)" [runshore-database-name] [mysql-schema]
#       (default wordpress-mysql; the schema defaults to the customer site's WordPress database)
#
# WHY : RunShore's Backup needs the customer's dedicated backup account (runshore_backup). This is the lab
#       equivalent of "the customer types it in": the password is read from the customer site's own copy and
#       handed straight to RunShore's Backup, never shown, saved or put on the clipboard.
# WHAT: 1. Asks RunShore (Lima) which engine the database is; reads that engine's backup password on the laptop
#          (~/.runshore-customer/<engine>-backup.env, as root, read-only) and shows only its fingerprint and length.
#       2. Asks, then POST /api/v1/observe/customer-databases/<name>/backup with user runshore_backup; the password
#          travels laptop -> Mac -> Lima on stdin only. Prints RunShore's answer (file, size, SHA-256).
set -u
VM=runshore-linux; WIN=runshore-laptop; DISTRO=RunShore-Customer-Ubuntu-24.04
NAME="${1:-wordpress-mysql}"; SCHEMA="${2:-}"
[[ "$NAME" =~ ^[a-z0-9][a-z0-9-]{1,40}$ ]] || { echo "STOP: '$NAME' is not a RunShore database name"; exit 1; }
[ -z "$SCHEMA" ] || [[ "$SCHEMA" =~ ^[A-Za-z0-9_]{1,64}$ ]] || { echo "STOP: '$SCHEMA' is not a schema name"; exit 1; }
MAC_REPO="${HOME}/runshore-v2-containerd"; TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/customer-backup-run-${TS}.log"; exec > >(tee "${LOG}") 2>&1
hdr() { printf '\n==== %s ====\n' "$*"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
API=http://127.0.0.1:8080/api/v1/observe/customer-databases

hdr "1. Which engine is ${NAME}? (RunShore, read-only)"
echo "+ limactl shell ${VM} -- curl -s ${API}"
ENGINE=$(limactl shell "${VM}" -- curl -s --max-time 20 "${API}" 2>/dev/null | python3 -c '
import json,sys
d=json.load(sys.stdin); n=sys.argv[1]
for r in d.get("databases") or []:
    if r.get("name")==n: print(r.get("engine","")); break' "$NAME" 2>/dev/null)
case "$ENGINE" in
  mysql)      FILE=mysql-backup.env;    KEY=MYSQL_BACKUP_PASSWORD ;;
  postgresql) FILE=postgres-backup.env; KEY=PG_BACKUP_PASSWORD ;;
  mongodb)    FILE=mongodb-backup.env;  KEY=MONGO_BACKUP_PASSWORD ;;
  "") echo "[FAIL] RunShore has no database called ${NAME} (or RunShore is not answering)."; finish 1 ;;
  *)  echo "[FAIL] ${NAME} is ${ENGINE}: customer Backup covers MySQL, PostgreSQL and MongoDB."; finish 1 ;;
esac
echo "  ${NAME}: ${ENGINE}; backup account runshore_backup; password file ~baptilin/.runshore-customer/${FILE}"
if [ "$ENGINE" = mysql ] && [ -z "$SCHEMA" ]; then
  SCHEMA=$(ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" "wsl.exe -d ${DISTRO} -u root -- grep WP_DB_NAME= /home/baptilin/.runshore-customer/customer-wordpress.env" 2>/dev/null | tr -d '\r' | sed 's/^WP_DB_NAME=//' | head -1)
  SCHEMA="${SCHEMA:-wordpress}"; echo "  MySQL schema: ${SCHEMA} (the customer site's WordPress database)"
fi
pw() { ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" "wsl.exe -d ${DISTRO} -u root -- grep ${KEY}= /home/baptilin/.runshore-customer/${FILE}" 2>/dev/null | tr -d '\r' | sed "s/^${KEY}=//" | head -1; }
FP=$(pw | tr -d '\n' | { IFS= read -r p; printf '%s %s' "$(printf %s "$p" | shasum -a 256 | cut -c1-8)" "${#p}"; })
echo "  customer site backup password: fingerprint ${FP% *}  length ${FP#* }"
[ "${FP#* }" -gt 0 ] 2>/dev/null || { echo "[FAIL] no backup password on the laptop: run runshore-v2-backup-accounts-v1 first. Nothing changed."; finish 1; }

hdr "2. Back up ${NAME} with runshore_backup"
read -r -p "Take a backup of ${NAME} now? (Type y and Enter. Do not paste other commands while this waits.) " A </dev/tty
[ "$A" = y ] || { echo "  Nothing done."; finish 0; }
limactl shell "${VM}" -- bash -c "cat > /tmp/rs-bkrun-${TS}.sh" <<'LIMA'
IFS= read -r PW; [ -n "$PW" ] || { echo "  [FAIL] no password arrived"; exit 3; }
API=http://127.0.0.1:8080/api/v1/observe/customer-databases; N="$1"; SCHEMA="${2:-}"
echo "  + POST ${API}/${N}/backup?workspace=customer   (Backup is a Customer-workspace action; user runshore_backup; body built in python from stdin; password not shown)"
code=$(PW="$PW" SCHEMA="$SCHEMA" python3 -c 'import json,os; b={"user":"runshore_backup","password":os.environ["PW"]}
if os.environ["SCHEMA"]: b["database"]=os.environ["SCHEMA"]
print(json.dumps(b))' | curl -s --max-time 900 -o /tmp/rs-bkrun.json -w "%{http_code}" -X POST -H "Content-Type: application/json" --data-binary @- "${API}/${N}/backup?workspace=customer")
unset PW
echo "    HTTP ${code}"; echo "$code" > /tmp/rs-bkrun.code
python3 - /tmp/rs-bkrun.json <<'PY'
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: print("    (no JSON answer)"); sys.exit()
for k in ("message","error"):
    if d.get(k): print("    "+str(d[k]))
b=d.get("backup") or d
for k in ("file","size","sha256","createdAt"):
    if b.get(k) not in (None,""): print("    %-9s %s" % (k, b[k]))
for c in d.get("checks") or []: print("    %-5s %s" % (c.get("status",""), c.get("text","")))
PY
rm -f /tmp/rs-bkrun.json
LIMA
pw | limactl shell "${VM}" -- bash "/tmp/rs-bkrun-${TS}.sh" "$NAME" "$SCHEMA" 2>&1 | tr -d '\r'
CODE=$(limactl shell "${VM}" -- bash -c "cat /tmp/rs-bkrun.code 2>/dev/null; rm -f /tmp/rs-bkrun.code /tmp/rs-bkrun-${TS}.sh" | tr -d '\r')

hdr "RESULT"
case "$CODE" in 2*) echo "  PASS. The backup is listed in RunShore: Customer > ${NAME} > ⋯ > View backups (download from there).";;
  *) echo "  FAIL (HTTP ${CODE:-none}): see RunShore's answer above. Nothing was saved.";; esac
finish 0
