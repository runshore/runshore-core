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
  if [ "$SHARED_SERVER" = 1 ]; then
    K get secret "$ROOT_SEC" -n "$NS" >/dev/null 2>&1 || { fail "shared server credentials Secret $ROOT_SEC is missing"; finish; }
    K get statefulset "$RES" -n "$NS" >/dev/null 2>&1 || { fail "shared server StatefulSet $RES is missing"; finish; }
    imp_wait_ready
  else
    imp_apply "$(imp_sts "percona/percona-server:${IMP_TARGET}" 3306 /var/lib/mysql "          args: [\"--log-bin-trust-function-creators=1\"]
          env: [{name: MYSQL_ROOT_PASSWORD, valueFrom: {secretKeyRef: {name: ${SEC}, key: ROOT_PASSWORD}}}]
          readinessProbe: {exec: {command: [bash, -c, 'MYSQL_PWD=\"\$MYSQL_ROOT_PASSWORD\" mysql -h127.0.0.1 -uroot -e \"SELECT 1\" >/dev/null']}, initialDelaySeconds: 15, periodSeconds: 10}")"
  fi
  show "mysql -uroot (in $POD): create isolated database $DBN and its dedicated account $APP_USER"
  if [ "$SHARED_SERVER" = 1 ]; then
    # Refuse an existing schema. The marker is written only after this job created it, so Drop
    # can never delete a pre-existing database when Validate fails or Provision is refused.
    printf "CREATE DATABASE \`%s\`;\n" "$DBN" \
      | imp_exec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot' \
      || { fail "database $DBN already exists or could not be created; existing server data was not reused"; finish; }
    if ! printf 'created-by-inhouse-import\n' > "$IMP_DIR/shared-db-created"; then
      printf "DROP DATABASE IF EXISTS \`%s\`;\n" "$DBN" \
        | imp_exec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot' >/dev/null 2>&1 || true
      fail "could not record ownership of newly-created database $DBN; rolled back the schema to protect shared-server data"
      finish
    fi
    chmod 600 "$IMP_DIR/shared-db-created"
    printf "CREATE USER IF NOT EXISTS '%s'@'%%' IDENTIFIED BY '%s';\nALTER USER '%s'@'%%' IDENTIFIED BY '%s';\nGRANT ALL PRIVILEGES ON \`%s\`.* TO '%s'@'%%';\n" "$APP_USER" "$(imp_get APP_PASSWORD)" "$APP_USER" "$(imp_get APP_PASSWORD)" "$DBN" "$APP_USER" \
      | imp_exec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot' && pass "database $DBN and account $APP_USER ready on shared server $RES" || fail "database created but its application account could not be configured; Drop this import to remove only $DBN"
  else
    printf "CREATE DATABASE IF NOT EXISTS \`%s\`;\nCREATE USER IF NOT EXISTS '%s'@'%%' IDENTIFIED BY '%s';\nALTER USER '%s'@'%%' IDENTIFIED BY '%s';\nGRANT ALL PRIVILEGES ON \`%s\`.* TO '%s'@'%%';\n" "$DBN" "$APP_USER" "$(imp_get APP_PASSWORD)" "$APP_USER" "$(imp_get APP_PASSWORD)" "$DBN" "$APP_USER" \
      | imp_exec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot' && pass "database $DBN and account $APP_USER ready on $RES" || fail "could not create $DBN"
  fi ;;
load)
  imp_copy "$CLEAN"
  show "mysql -u runshore_app $DBN < dump (in $POD; password on stdin)"
  out="$(imp_get APP_PASSWORD | imp_exec "read -r P; MYSQL_PWD=\"\$P\" mysql -u $APP_USER $DBN < /tmp/import.dump 2>&1; echo RC=\$?; rm -f /tmp/import.dump")"
  if printf '%s' "$out" | grep -q 'RC=0'; then pass "dump loaded into $DBN"; else fail "the load stopped (first error below)"; printf '%s\n' "$out" | grep -v '^RC=' | head -3 | sed 's/^/    /'; fi ;;
verify)
  show "information_schema.tables count for $DBN; account runshore_monitor (SELECT, PROCESS, REPLICATION CLIENT)"
  out="$(printf "SELECT CONCAT('COUNTS ', COUNT(*), ' ', COALESCE(SUM(TABLE_ROWS),0)) FROM information_schema.tables WHERE table_schema='%s';\nCREATE USER IF NOT EXISTS '%s'@'%%' IDENTIFIED BY '%s';\nALTER USER '%s'@'%%' IDENTIFIED BY '%s';\nGRANT SELECT ON \`%s\`.* TO '%s'@'%%';\nGRANT PROCESS, REPLICATION CLIENT ON *.* TO '%s'@'%%';\n" "$DBN" "$MONITOR_USER" "$(imp_get MONITOR_PASSWORD)" "$MONITOR_USER" "$(imp_get MONITOR_PASSWORD)" "$DBN" "$MONITOR_USER" "$MONITOR_USER" | imp_exec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -N -uroot 2>&1')"
  set -- $(printf '%s\n' "$out" | sed -n 's/^COUNTS //p')
  [ "${1:-0}" -gt 0 ] 2>/dev/null && pass "$DBN holds $1 tables, about ${2:-0} rows" || fail "$DBN holds no tables after the load"
  [ "$FAILS" -eq 0 ] && imp_record 3306 "$MONITOR_USER" "$DBN" ;;
esac
finish
