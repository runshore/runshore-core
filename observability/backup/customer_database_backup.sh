#!/usr/bin/env bash
# Streams a CUSTOMER-owned database backup to stdout. Diagnostics go to stderr.
# The one-time backup password is read from stdin and is never placed in argv,
# environment inherited by the host runner, logs, or the monitoring secret.
set -Eeuo pipefail
umask 077

ENGINE="${1:-}"
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
show() { printf '  + %s\n' "$*" >&2; }
pass() { printf 'CHECK PASS %s\n' "$*" >&2; }
warn() { printf 'CHECK WARN %s\n' "$*" >&2; }
fail() { printf 'CHECK FAIL %s\n' "$*" >&2; }

. "$R/observability/lib/customer_db_where.sh"

for v in CDB_NAME CDB_LOCATION CDB_PORT CDB_BACKUP_USER; do
  [[ -n "${!v:-}" ]] || { fail "missing input $v"; exit 2; }
done
[[ "$CDB_NAME" =~ ^[a-z0-9][a-z0-9-]{1,40}$ ]] || { fail "invalid database record name"; exit 2; }
[[ "$CDB_PORT" =~ ^[0-9]{1,5}$ ]] || { fail "invalid database port"; exit 2; }
(( CDB_PORT >= 1 && CDB_PORT <= 65535 )) || { fail "database port is out of range"; exit 2; }
[[ "$CDB_BACKUP_USER" =~ ^[A-Za-z0-9_.@-]{1,64}$ ]] || { fail "invalid backup account"; exit 2; }
IFS= read -r BACKUP_PASSWORD || { fail "backup password was not supplied"; exit 2; }
[[ -n "$BACKUP_PASSWORD" ]] || { fail "backup password is empty"; exit 2; }
PASS="$BACKUP_PASSWORD"
unset BACKUP_PASSWORD

if [[ "$CDB_LOCATION" == "this" ]]; then
  HOST="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null || true)"
  [[ -n "$HOST" ]] || { fail "could not resolve the Kubernetes node address"; exit 2; }
else
  HOST="${CDB_HOST:-}"
fi
[[ "$HOST" =~ ^[A-Za-z0-9.:-]{1,253}$ ]] || { fail "invalid database host"; exit 2; }

# Search the PMM namespace first, then other running cluster pods, then this host.
envval() { sed -nE "s/^(export[[:space:]]+)?$1=\"?([^\"]*)\"?.*/\2/p" "$R/shared/env/pmm.env" 2>/dev/null | head -1; }
NS="$(envval PMM_NAMESPACE)"; NS="${NS:-pmm}"
POD="$(kubectl get pods -n "$NS" -l app.kubernetes.io/component=pmm-server --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
if [[ -n "$POD" ]]; then
  PMM_CTR="$(kubectl get pod "$POD" -n "$NS" -o jsonpath='{.spec.containers[0].name}' 2>/dev/null || true)"
  PMM_CTR="${PMM_CTR:-pmm}"
else
  POD="__no_pmm_pod__"
  PMM_CTR="none"
fi
CDB_EXTRA_NAMESPACES="$(kubectl get namespaces -o jsonpath='{range .items[*]}{.metadata.name}{" "}{end}' 2>/dev/null || true)"
export CDB_EXTRA_NAMESPACES

case "$ENGINE" in
  mysql) CLIENT="mysqldump" ;;
  postgresql) CLIENT="pg_dump" ;;
  mongodb) CLIENT="mongodump" ;;
  sybase) fail "SAP ASE requires a configured Backup Server and dump device; this streaming adapter does not support it"; exit 3 ;;
  *) fail "unsupported database engine"; exit 2 ;;
esac

cdb_choose_place "$CLIENT" "$HOST"
[[ -n "$CDB_PLACE" ]] || { fail "no running pod or host has $CLIENT installed"; exit 3; }
# The native backup client connection below is the authoritative network/TLS
# check. Do not use cdb_net_check here: its `pod` branch assumes a preceding
# PMM-specific probe, which this independent backup path deliberately skips.

case "$ENGINE" in
  mysql)
    [[ "${CDB_DATABASE:-}" =~ ^[A-Za-z0-9_][A-Za-z0-9_$-]{0,62}$ ]] || {
      fail "provide one valid MySQL database/schema name (letters, digits, underscore, dollar or dash)"
      exit 2
    }
    SSL_ARGS=(--ssl)
    if cdb_run MYSQL_PWD sh -c 'mysqldump --help 2>/dev/null | grep -q -- "--ssl-mode"' >/dev/null 2>&1; then
      SSL_ARGS=(--ssl-mode=REQUIRED)
    fi
    # Match the proven WordPress/PITR pattern: dump exactly one application
    # database. The Inhouse MySQL importer expects one schema per dump.
    cdb_run MYSQL_PWD mysqldump --no-defaults --single-transaction --quick \
      --routines --triggers --events --hex-blob "${SSL_ARGS[@]}" \
      --host="$CDB_ADDR" --port="$CDB_PORT" --user="$CDB_BACKUP_USER" \
      --databases "$CDB_DATABASE" | gzip -c
    ;;
  postgresql)
    [[ -n "${CDB_DATABASE:-}" ]] || { fail "PostgreSQL backup requires the registered database name"; exit 2; }
    cdb_run PGPASSWORD pg_dump --no-password --format=custom --no-owner --no-acl \
      --dbname="host=$CDB_ADDR port=$CDB_PORT dbname=$CDB_DATABASE user=$CDB_BACKUP_USER sslmode=require"
    ;;
  mongodb)
    # mongodump accepts a YAML config file. The URI (including password) is
    # written to a mode-0600 temporary file, never passed as a process argument.
    CFG="$(python3 -c 'import json,sys,urllib.parse; pw=sys.stdin.readline().rstrip("\n"); u=urllib.parse.quote(sys.argv[3],safe=""); p=urllib.parse.quote(pw,safe=""); uri="mongodb://%s:%s@%s:%s/?authSource=admin&tls=true"%(u,p,sys.argv[1],sys.argv[2]); print("uri: "+json.dumps(uri))' "$CDB_ADDR" "$CDB_PORT" "$CDB_BACKUP_USER" <<<"$PASS")"
    if [[ "$CDB_PLACE" == "host" ]]; then
      CFG_FILE="$(mktemp)"
      trap 'rm -f "$CFG_FILE"' EXIT
      chmod 600 "$CFG_FILE"
      printf '%s\n' "$CFG" > "$CFG_FILE"
      mongodump --config="$CFG_FILE" --archive --gzip
    else
      printf '%s\n' "$CFG" | kubectl exec -i -n "$CDB_PNS" "$CDB_PPOD" -c "$CDB_PCTR" -- \
        sh -c 'set -e; umask 077; f=$(mktemp); trap '\''rm -f "$f"'\'' EXIT; cat > "$f"; mongodump --config="$f" --archive --gzip'
    fi
    ;;
esac
