#!/usr/bin/env bash
# inhouse/import/mongodb/import.sh   (runshore-inhouse-import)
# MongoDB dump (mongodump --archive, optionally --gzip) into its own Percona Server for MongoDB instance; users, roles and the admin/config/local databases are never restored.
# Usage: import.sh validate|provision|load|verify|drop|stop|start   (inputs and output: ../lib/imp.sh)
set -u
STAGE="${1:-}"
case "$STAGE" in validate|provision|load|verify|drop|stop|start) ;; *) echo "usage: $0 validate|provision|load|verify|drop|stop|start"; echo "RESULT=FAIL"; exit 2;; esac
R="${R:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
. "$R/inhouse/import/lib/imp.sh"
imp_inputs
imp_lifecycle   # drop | stop | start (v2)
MAGIC="$(head -c 4 "$IMP_DUMP" 2>/dev/null | od -An -tx1 | tr -d ' \n')"
case "$STAGE" in
validate)
  case "$MAGIC" in
    1f8b*) cp "$IMP_DUMP" "$CLEAN"; pass "gzip mongodump archive";;
    6de29981) cp "$IMP_DUMP" "$CLEAN"; pass "mongodump archive";;
    *) fail "not a mongodump archive: use mongodump --archive (optionally --gzip)";;
  esac
  pass "restored without users, roles or the admin/config/local databases"
  case "$IMP_TARGET" in 6.0|7.0|8.0) pass "target Percona Server for MongoDB $IMP_TARGET";; *) fail "target version $IMP_TARGET is not offered (6.0, 7.0, 8.0)";; esac ;;
provision)
  imp_cluster; imp_secret
  imp_apply "$(imp_sts "percona/percona-server-mongodb:${IMP_TARGET}" 27017 /data/db "          args: [\"--wiredTigerCacheSizeGB\", \"0.25\"]
          env:
            - {name: MONGO_INITDB_ROOT_USERNAME, value: root}
            - {name: MONGO_INITDB_ROOT_PASSWORD, valueFrom: {secretKeyRef: {name: ${SEC}, key: ROOT_PASSWORD}}}
          readinessProbe: {tcpSocket: {port: 27017}, initialDelaySeconds: 10, periodSeconds: 10}")"
  imp_exec 'command -v mongorestore >/dev/null' && pass "mongorestore available in the instance" || fail "mongorestore is not in percona/percona-server-mongodb:${IMP_TARGET}" ;;
load)
  imp_copy "$CLEAN"; GZ=""; case "$MAGIC" in 1f8b*) GZ="--gzip";; esac
  show "mongorestore --archive $GZ --nsExclude admin.* config.* local.* (in $POD; password on stdin; users and roles not restored)"
  out="$(imp_get ROOT_PASSWORD | imp_exec "read -r P; mongorestore --quiet -u root -p \"\$P\" --authenticationDatabase admin --archive=/tmp/import.dump $GZ --nsExclude='admin.*' --nsExclude='config.*' --nsExclude='local.*' 2>&1; echo RC=\$?; rm -f /tmp/import.dump")"
  if printf '%s' "$out" | grep -q 'RC=0'; then pass "archive restored"; else fail "mongorestore stopped (last lines below)"; printf '%s\n' "$out" | grep -v '^RC=' | tail -3 | sed 's/^/    /'; fi ;;
verify)
  JS="let d=0,c=0,n=0;db.adminCommand({listDatabases:1}).databases.filter(x=>!['admin','config','local'].includes(x.name)).forEach(x=>{d++;const s=db.getSiblingDB(x.name);s.getCollectionNames().forEach(k=>{c++;n+=s.getCollection(k).estimatedDocumentCount()})});print('COUNTS '+d+' '+c+' '+n)"
  out="$(imp_get ROOT_PASSWORD | imp_exec "read -r P; mongosh --quiet -u root -p \"\$P\" --authenticationDatabase admin --eval \"$JS\"")"
  set -- $(printf '%s\n' "$out" | sed -n 's/^COUNTS //p')
  [ "${2:-0}" -gt 0 ] 2>/dev/null && pass "${1:-0} databases, ${2:-0} collections, about ${3:-0} documents" || fail "no collections after the restore"
  show "user runshore_monitor in admin (clusterMonitor, readAnyDatabase; password on stdin)"
  out="$( { imp_get ROOT_PASSWORD; echo; imp_get MONITOR_PASSWORD; echo; } | imp_exec "read -r P; read -r M; mongosh --quiet -u root -p \"\$P\" --authenticationDatabase admin --eval \"const a=db.getSiblingDB('admin');const r=[{role:'clusterMonitor',db:'admin'},{role:'readAnyDatabase',db:'admin'}];if(a.getUser('runshore_monitor')){a.updateUser('runshore_monitor',{pwd:'\$M',roles:r})}else{a.createUser({user:'runshore_monitor',pwd:'\$M',roles:r})};print('MONOK')\"")"
  printf '%s' "$out" | grep -q MONOK && pass "account runshore_monitor ready" || fail "could not create runshore_monitor"
  [ "$FAILS" -eq 0 ] && imp_record 27017 runshore_monitor admin ;;
esac
finish
