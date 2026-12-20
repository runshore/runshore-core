#!/usr/bin/env bash
# inhouse/import/mysql/import.sh   (runshore-inhouse-import)
# MySQL dump (mysqldump .sql / .sql.gz) into its own Percona Server instance; loaded by a non-privileged account that owns only its database.
# v2: passwords via MYSQL_PWD (no command-line warning to filter: grep -v used to turn a silent success into exit 1);
# ready only when the final server answers over TCP (the entrypoint's init server listens on the socket only).
# Usage: import.sh validate|provision|load|verify|drop|stop|start   (inputs and output: ../lib/imp.sh)
set -u
STAGE="${1:-}"
case "$STAGE" in validate|provision|load|verify|drop|stop|start) ;; *) echo "usage: $0 validate|provision|load|verify|drop|stop|start"; echo "RESULT=FAIL"; exit 2;; esac
R="${R:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
. "$R/inhouse/import/lib/imp.sh"
imp_inputs
imp_lifecycle   # drop | stop | start (v2)
case "$STAGE" in
validate)
  imp_sanitize mysql; [ $? = 2 ] && fail "not a plain SQL dump: use mysqldump (.sql or .sql.gz)"
  case "$IMP_TARGET" in 5.7|8.0|8.4) pass "target Percona Server $IMP_TARGET";; *) fail "target version $IMP_TARGET is not offered (5.7, 8.0, 8.4)";; esac ;;
provision)
  imp_cluster; imp_secret
  imp_apply "$(imp_sts "percona/percona-server:${IMP_TARGET}" 3306 /var/lib/mysql "          args: [\"--log-bin-trust-function-creators=1\"]
          env: [{name: MYSQL_ROOT_PASSWORD, valueFrom: {secretKeyRef: {name: ${SEC}, key: ROOT_PASSWORD}}}]
          readinessProbe: {exec: {command: [bash, -c, 'MYSQL_PWD=\"\$MYSQL_ROOT_PASSWORD\" mysql -h127.0.0.1 -uroot -e \"SELECT 1\" >/dev/null']}, initialDelaySeconds: 15, periodSeconds: 10}")"
  show "mysql -uroot (in $POD): CREATE DATABASE $DBN; user runshore_app with ALL on $DBN.* only (password on stdin)"
  printf "CREATE DATABASE IF NOT EXISTS \`%s\`;\nCREATE USER IF NOT EXISTS 'runshore_app'@'%%' IDENTIFIED BY '%s';\nALTER USER 'runshore_app'@'%%' IDENTIFIED BY '%s';\nGRANT ALL PRIVILEGES ON \`%s\`.* TO 'runshore_app'@'%%';\n" "$DBN" "$(imp_get APP_PASSWORD)" "$(imp_get APP_PASSWORD)" "$DBN" \
    | imp_exec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot' && pass "database $DBN and account runshore_app ready" || fail "could not create $DBN" ;;
load)
  imp_copy "$CLEAN"
  show "mysql -u runshore_app $DBN < dump (in $POD; password on stdin)"
  out="$(imp_get APP_PASSWORD | imp_exec "read -r P; MYSQL_PWD=\"\$P\" mysql -u runshore_app $DBN < /tmp/import.dump 2>&1; echo RC=\$?; rm -f /tmp/import.dump")"
  if printf '%s' "$out" | grep -q 'RC=0'; then pass "dump loaded into $DBN"; else fail "the load stopped (first error below)"; printf '%s\n' "$out" | grep -v '^RC=' | head -3 | sed 's/^/    /'; fi ;;
verify)
  show "information_schema.tables count for $DBN; account runshore_monitor (SELECT, PROCESS, REPLICATION CLIENT)"
  out="$(printf "SELECT CONCAT('COUNTS ', COUNT(*), ' ', COALESCE(SUM(TABLE_ROWS),0)) FROM information_schema.tables WHERE table_schema='%s';\nCREATE USER IF NOT EXISTS 'runshore_monitor'@'%%' IDENTIFIED BY '%s';\nALTER USER 'runshore_monitor'@'%%' IDENTIFIED BY '%s';\nGRANT SELECT, PROCESS, REPLICATION CLIENT ON *.* TO 'runshore_monitor'@'%%';\n" "$DBN" "$(imp_get MONITOR_PASSWORD)" "$(imp_get MONITOR_PASSWORD)" | imp_exec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -N -uroot 2>&1')"
  set -- $(printf '%s\n' "$out" | sed -n 's/^COUNTS //p')
  [ "${1:-0}" -gt 0 ] 2>/dev/null && pass "$DBN holds $1 tables, about ${2:-0} rows" || fail "$DBN holds no tables after the load"
  [ "$FAILS" -eq 0 ] && imp_record 3306 runshore_monitor "$DBN" ;;
esac
finish
