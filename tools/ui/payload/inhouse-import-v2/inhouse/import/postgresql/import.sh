#!/usr/bin/env bash
# inhouse/import/postgresql/import.sh   (runshore-inhouse-import)
# PostgreSQL dump (plain .sql / .sql.gz, or pg_dump custom format) into its own PostgreSQL instance; loaded by a non-superuser that owns only its database.
# Usage: import.sh validate|provision|load|verify|drop|stop|start   (inputs and output: ../lib/imp.sh)
set -u
STAGE="${1:-}"
case "$STAGE" in validate|provision|load|verify|drop|stop|start) ;; *) echo "usage: $0 validate|provision|load|verify|drop|stop|start"; echo "RESULT=FAIL"; exit 2;; esac
R="${R:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
. "$R/inhouse/import/lib/imp.sh"
imp_inputs
imp_lifecycle   # drop | stop | start (v2)
FMT="$(head -c 5 "$IMP_DUMP" 2>/dev/null)"
case "$STAGE" in
validate)
  if [ "$FMT" = PGDMP ]; then
    cp "$IMP_DUMP" "$CLEAN" && pass "pg_dump custom format: restored with pg_restore --no-owner --no-privileges as a non-superuser (grants, roles and owners are not applied)"
  else imp_sanitize postgresql; [ $? = 2 ] && fail "not a PostgreSQL dump: use pg_dump (plain .sql / .sql.gz or custom format)"; fi
  case "$IMP_TARGET" in 13|14|15|16|17) pass "target PostgreSQL $IMP_TARGET";; *) fail "target version $IMP_TARGET is not offered (13-17)";; esac ;;
provision)
  imp_cluster; imp_secret
  imp_apply "$(imp_sts "postgres:${IMP_TARGET}" 5432 /var/lib/postgresql/data "          env:
            - {name: POSTGRES_PASSWORD, valueFrom: {secretKeyRef: {name: ${SEC}, key: ROOT_PASSWORD}}}
            - {name: PGDATA, value: /var/lib/postgresql/data/pgdata}
          readinessProbe: {exec: {command: [pg_isready, -U, postgres]}, initialDelaySeconds: 10, periodSeconds: 10}")"
  show "psql -U postgres (in $POD): role runshore_app (no superuser), database $DBN owned by it (password on stdin)"
  printf "DO \$\$BEGIN IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='runshore_app') THEN CREATE ROLE runshore_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE; END IF; END\$\$;\nALTER ROLE runshore_app PASSWORD '%s';\nSELECT 'CREATE DATABASE %s OWNER runshore_app' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname='%s')\\\\gexec\n" "$(imp_get APP_PASSWORD)" "$DBN" "$DBN" \
    | imp_exec 'psql -q -v ON_ERROR_STOP=1 -U postgres' >/dev/null && pass "database $DBN and role runshore_app ready" || fail "could not create $DBN" ;;
load)
  imp_copy "$CLEAN"
  if [ "$FMT" = PGDMP ]; then cmd="pg_restore --no-owner --no-privileges -h 127.0.0.1 -U runshore_app -d $DBN /tmp/import.dump"; else cmd="psql -q -h 127.0.0.1 -U runshore_app -d $DBN -f /tmp/import.dump"; fi
  show "$cmd   (in $POD; password on stdin)"
  out="$(imp_get APP_PASSWORD | imp_exec "read -r P; PGPASSWORD=\"\$P\" $cmd 2>&1; echo RC=\$?; rm -f /tmp/import.dump")"
  errs="$(printf '%s\n' "$out" | grep -c 'ERROR' || true)"
  if [ "${errs:-0}" -eq 0 ]; then pass "dump loaded into $DBN"
  else warn "dump loaded into $DBN with $errs errors (first below; statements a non-superuser may not run are refused)"; printf '%s\n' "$out" | grep 'ERROR' | head -3 | sed 's/^/    /'; fi ;;
verify)
  out="$(imp_exec "psql -At -U postgres -d $DBN -c \"SELECT 'COUNTS '||count(*)||' '||coalesce(sum(n_live_tup),0) FROM pg_stat_user_tables\"")"
  set -- $(printf '%s\n' "$out" | sed -n 's/^COUNTS //p')
  [ "${1:-0}" -gt 0 ] 2>/dev/null && pass "$DBN holds $1 tables, about ${2:-0} rows" || fail "$DBN holds no tables after the load"
  show "role runshore_monitor (pg_monitor, CONNECT on $DBN; password on stdin)"
  printf "DO \$\$BEGIN IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='runshore_monitor') THEN CREATE ROLE runshore_monitor LOGIN; END IF; END\$\$;\nALTER ROLE runshore_monitor PASSWORD '%s';\nGRANT pg_monitor TO runshore_monitor;\nGRANT CONNECT ON DATABASE %s TO runshore_monitor;\n" "$(imp_get MONITOR_PASSWORD)" "$DBN" \
    | imp_exec 'psql -q -v ON_ERROR_STOP=1 -U postgres' >/dev/null && pass "account runshore_monitor ready" || fail "could not create runshore_monitor"
  [ "$FAILS" -eq 0 ] && imp_record 5432 runshore_monitor "$DBN" ;;
esac
finish
