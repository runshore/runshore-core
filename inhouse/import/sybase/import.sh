#!/usr/bin/env bash
# inhouse/import/sybase/import.sh   (runshore-inhouse-import)
# SAP ASE 16.1 database dump (dump database file) into its own ASE instance (DEMO's image sybase-ase-installed). Loaded with load database: no SQL from the customer runs.
# Usage: import.sh validate|provision|load|verify|drop|stop|start   (inputs and output: ../lib/imp.sh)
set -u
STAGE="${1:-}"
case "$STAGE" in validate|provision|load|verify|drop|stop|start) ;; *) echo "usage: $0 validate|provision|load|verify|drop|stop|start"; echo "RESULT=FAIL"; exit 2;; esac
R="${R:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
. "$R/inhouse/import/lib/imp.sh"
imp_inputs
imp_lifecycle   # drop | stop | start (v2)
SAPW="$(sed -n 's/^SY_CFG_ASE_PASSWORD=//p' "$R/db-platform/sybase/image/response-file.txt" 2>/dev/null | tail -1)"
ISQL='. /opt/sap/SYBASE.sh >/dev/null 2>&1; isql -Usa -SSYBASE -w2000'
case "$STAGE" in
validate)
  python3 - "$IMP_DUMP" <<'PY' && pass "binary ASE dump ($(du -h "$IMP_DUMP" | cut -f1)); loaded with load database, no customer SQL runs" || fail "not an ASE dump file (it reads as text)"
import sys
b = open(sys.argv[1], "rb").read(4096)
sys.exit(0 if b and sum(1 for x in b if x < 9 or (13 < x < 32)) > len(b) // 20 else 1)
PY
  cp "$IMP_DUMP" "$CLEAN"
  [ "$IMP_TARGET" = 16.1 ] && pass "target SAP ASE 16.1" || fail "target version $IMP_TARGET is not offered (16.1)"
  [ -n "$SAPW" ] && pass "ASE sa password found (db-platform/sybase/image/response-file.txt, not shown)" || fail "SY_CFG_ASE_PASSWORD not found in the response file"
  [ "${IMP_SCOPE:-kubernetes}" = kubernetes ] && pass "local cluster ${IMP_KUBE_CONTEXT:-} (SAP ASE copies are local only)" || fail "SAP ASE copies are local only (ASE is not offered on AWS, Azure or GCP); the Inhouse cluster is ${IMP_KUBE_CONTEXT:-?} (${IMP_SCOPE})" ;;
provision)
  imp_cluster; imp_secret
  case "${IMP_KUBE_CONTEXT:-k3s}" in
    k3s*)
      show "sudo k3s ctr -n k8s.io images ls -q | grep sybase-ase-installed"
      sudo -n k3s ctr -n k8s.io images ls -q 2>/dev/null | grep -q 'sybase-ase-installed' && pass "image sybase-ase-installed is in the cluster" || { fail "image sybase-ase-installed is not in the cluster: deploy Sybase once in DEMO (it builds the image)"; finish; } ;;
    *) warn "image sybase-ase-installed checked only on k3s; on ${IMP_KUBE_CONTEXT} the pod reports it if it is missing" ;;
  esac
  STORAGE="$(( $(wc -c < "$IMP_DUMP") * 4 / 1073741824 + 5 ))Gi"
  imp_apply "$(imp_sts "sybase-ase-installed:latest" 5000 /opt/sap/data "          command: [/bin/bash, -c]
          args:
            - |
              set -e
              sed -i \"s/sybase-image-builder/\$(hostname)/g\" /opt/sap/interfaces
              RUN=/opt/sap/ASE-16_1/install/RUN_SYBASE
              sed -E -i 's#-c[^[:space:]\\\\]*SYBASE\\.cfg#-c/opt/sap/data/SYBASE.cfg#' \"\$RUN\"
              exec \"\$RUN\"
          readinessProbe: {tcpSocket: {port: 5000}, initialDelaySeconds: 30, periodSeconds: 10}" "      initContainers:
        - name: seed
          image: sybase-ase-installed:latest
          imagePullPolicy: IfNotPresent
          command: [/bin/bash, -c, '[ -f /seed/master.dat ] || { cp -a /opt/sap/data/. /seed/; cp -a /opt/sap/ASE-16_1/SYBASE.cfg /seed/; }; chown -R sybase:sybase /seed']
          volumeMounts: [{name: data, mountPath: /seed}]")" ;;
load)
  imp_copy "$CLEAN"
  imp_exec 'mv /tmp/import.dump /opt/sap/data/import.dmp && chmod 644 /opt/sap/data/import.dmp' && pass "dump placed for ASE" || { fail "could not place the dump"; finish; }
  MB=$(( $(wc -c < "$IMP_DUMP") / 1048576 )); D=$(( MB * 3 > 200 ? MB * 3 : 200 )); L=$(( D / 4 > 100 ? D / 4 : 100 ))
  show "isql -Usa: disk init ${DBN}_data ${D}M + ${DBN}_log ${L}M; create database $DBN for load; load database; online database (password on stdin)"
  out="$(printf '%s\nif not exists (select 1 from master..sysdatabases where name = "%s")\nbegin\n  disk init name = "%s_data", physname = "/opt/sap/data/%s_data.dat", size = "%sM"\n  disk init name = "%s_log", physname = "/opt/sap/data/%s_log.dat", size = "%sM"\n  create database %s on %s_data = "%sM" log on %s_log = "%sM" for load\nend\ngo\nload database %s from "/opt/sap/data/import.dmp"\ngo\nonline database %s\ngo\n' "$SAPW" "$DBN" "$DBN" "$DBN" "$D" "$DBN" "$DBN" "$L" "$DBN" "$DBN" "$D" "$DBN" "$L" "$DBN" "$DBN" | imp_exec "$ISQL" 2>&1)"
  imp_exec 'rm -f /opt/sap/data/import.dmp' || true
  if printf '%s\n' "$out" | grep -qE 'Msg [0-9]+, Level (1[6-9]|2[0-9])'; then fail "ASE refused the load (first errors below)"; printf '%s\n' "$out" | grep -A1 -E 'Msg [0-9]+, Level (1[6-9]|2[0-9])' | head -4 | sed 's/^/    /'
  else pass "dump loaded and database $DBN online"; fi ;;
verify)
  out="$(printf '%s\nselect "COUNTS " + convert(varchar, count(*)) + " " + convert(varchar, sum(row_count(db_id("%s"), id))) from %s..sysobjects where type = "U"\ngo\nif not exists (select 1 from master..syslogins where name = "runshore_monitor") exec sp_addlogin runshore_monitor, "%s", master\nelse exec sp_password "%s", "%s", runshore_monitor\ngo\nexec sp_role "grant", mon_role, runshore_monitor\ngo\nexec sp_configure "enable monitoring", 1\ngo\nprint "MONOK"\ngo\n' "$SAPW" "$DBN" "$DBN" "$(imp_get MONITOR_PASSWORD 2>/dev/null)" "$SAPW" "$(imp_get MONITOR_PASSWORD 2>/dev/null)" | imp_exec "$ISQL" 2>&1)"
  set -- $(printf '%s\n' "$out" | sed -n 's/^ *COUNTS //p')
  [ "${1:-0}" -gt 0 ] 2>/dev/null && pass "$DBN holds $1 tables, about ${2:-0} rows" || fail "$DBN holds no user tables after the load"
  printf '%s' "$out" | grep -q MONOK && pass "login runshore_monitor ready (mon_role)" || fail "could not create runshore_monitor"
  [ "$FAILS" -eq 0 ] && imp_record 5000 runshore_monitor "$DBN" ;;
esac
finish
