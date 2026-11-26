#!/usr/bin/env bash
###############################################################################
# tools/client-apps/sybase-java/lib.sh
#
# Shared functions for deploy.sh and teardown.sh (Spring Boot Customer Orders
# on SAP ASE). Sourced, never run directly. macOS bash 3.2 compatible.
#
# Conventions (same as the other RunShore client-app scripts):
#   - every command that changes something is shown before it runs ("+ ...")
#   - phases run without prompts (phase_start prints the phase; SJ_PHASE_PAUSE)
#   - nothing is trusted on exit code alone: ASE output is checked for
#     "Msg ..., Level 11+" and for the expected markers / CHECK lines
#   - passwords come only from Kubernetes Secrets; they are passed by file or
#     stdin, never on a command line, never printed or logged
#   - the report is saved in sybase-java/runtime/logs/<name>_<time>.log and
#     copied to the clipboard at the end (pbcopy)
# Scope: database runshore_app only (the executor is fixed to it). Never
#   assessmentdb, never the platform-sybase Deployment or its collectors --
#   except deploy.sh phase 2, which installs only what runshore_app needs and is
#   missing (its volumes and mounts, its two devices, the database itself).
###############################################################################

SJ_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"            # tools/client-apps/sybase-java
APPS="$(cd "$SJ_DIR/.." && pwd)"                                   # tools/client-apps
REPO="$(cd "$APPS/../.." && pwd)"
EXEC="$SJ_DIR/execute_sql.sh"           # application SQL executor (runshore_app only, admin Secret)
SQLD="$SJ_DIR/sql"
LAUNCHER="$APPS/runshore_apps.sh"
MANIFEST="$SJ_DIR/kubernetes/ase-relay.yaml"
APPDIR="$SJ_DIR/application"
JAR="$APPDIR/target/sybase-customer-orders-1.0.0.jar"
NS="sybase"; DEPLOY="platform-sybase"; CONTAINER="sybase"; RELAY="runshore-app-ase-relay"
APP_LOGIN="runshore_app";      APP_SECRET="runshore-app-credentials"
WL_LOGIN="runshore_workload";  WL_SECRET="runshore-workload-credentials"
ISQL="/opt/sap/OCS-16_1/bin/isql"; PROFILE="/opt/sap/SYBASE.sh"
ST="$HOME/.runshore-apps"; EVD="$REPO/runtime/assessments/sybasejava"
TS="$(date +%Y%m%d_%H%M%S)"

# ---------------------------------------------------------------- report and prompts
sj_init_report() {   # sj_init_report <name>: tee everything into a report, clipboard at exit
  REPORT="$(mktemp)"; WORK="$(mktemp -d)"; POD=""; REMOTE_DIR=""
  trap sj_cleanup EXIT
  exec > >(tee "$REPORT") 2>&1
  SJ_REPORT_NAME="$1"
  echo "== RunShore Sybase Java: $1 == $(date '+%Y-%m-%d %H:%M:%S %Z')"
}
sj_cleanup() {
  rm -rf "$WORK"
  [[ -n "${POD:-}" && -n "${REMOTE_DIR:-}" ]] && kubectl exec -n "$NS" "$POD" -c "$CONTAINER" -- rm -rf "$REMOTE_DIR" >/dev/null 2>&1
  unset SYBASE_DB_PASSWORD
  sleep 0.3
  local log="$SJ_DIR/runtime/logs/${SJ_REPORT_NAME:-run}_$TS.log"
  mkdir -p "$SJ_DIR/runtime/logs" && cp "$REPORT" "$log" && echo "Log: tools/client-apps/sybase-java/runtime/logs/$(basename "$log")"
  command -v pbcopy >/dev/null && pbcopy < "$REPORT" && echo "(report copied to clipboard)"
  return 0
}
run() { echo "+ $*"; "$@"; }
fail() { echo; echo "[FAIL] $*"; exit 1; }
phase_start() {      # phase_start "<n. title>" "<what it will do>"
  echo; echo "=================================================================="
  echo "=== PHASE $1"; echo "    $2"
  # No prompt when SJ_NO_PROMPT=1 (teardown, deploy). SJ_PHASE_PAUSE=<seconds> waits
  # before the phase instead, so a page that refreshes every 5 s can show each step.
  if [[ "${SJ_NO_PROMPT:-0}" == 1 ]]; then
    [[ "${SJ_PHASE_PAUSE:-0}" -gt 0 ]] && { echo "    (pausing ${SJ_PHASE_PAUSE} s so the page can catch up)"; sleep "$SJ_PHASE_PAUSE"; }
    return 0
  fi
  echo "Continue with this phase? (Type y and Enter. Do not paste other commands while this waits.)"
  local a; read -r a < /dev/tty || a=""
  [[ "$a" == "y" ]] || { echo "[STOP] stopped before phase $1. Phases before it are complete; rerun to continue."; exit 0; }
}
b64dec() { python3 -c 'import sys,base64; sys.stdout.write(base64.b64decode(sys.stdin.read()).decode())'; }
secret_exists() { kubectl get secret "$1" -n "$NS" >/dev/null 2>&1; }
secret_value() { kubectl get secret "$1" -n "$NS" -o jsonpath="{.data.$2}" 2>/dev/null | b64dec; }
apps() { bash "$LAUNCHER" "$@" 2>&1 | grep -vE 'copied to clipboard|^Report'; return "${PIPESTATUS[0]}"; }
http_get() { curl -s -m 10 "http://127.0.0.1:8082$1"; }

# ---------------------------------------------------------------- SQL as administrator
# run_sql <file> <label>: through execute_sql.sh; sets OUT (output) and SQL_OK (1/0)
run_sql() {
  echo "+ execute_sql.sh ${1#$REPO/}"
  local rc; set +e; OUT="$(cd "$REPO" && bash "$EXEC" "$1" 2>&1)"; rc=$?; set -e
  printf '%s\n' "$OUT"
  SQL_OK=1
  (( rc == 0 )) || { echo "[CHECK] $2: executor exit code $rc"; SQL_OK=0; }
  grep -q '\[PASS\] SQL execution completed successfully' <<< "$OUT" || { echo "[CHECK] $2: executor PASS line missing"; SQL_OK=0; }
  grep -Eq '^Msg [0-9]+, Level (1[1-9]|[2-9][0-9])' <<< "$OUT" && { echo "[CHECK] $2: ASE error lines present"; SQL_OK=0; }
  return 0
}
# checks_ok <count> <marker>: after run_sql, all CHECK lines OK and the marker present
checks_ok() {
  (( SQL_OK == 1 )) || return 1
  grep -q 'CHECK FAIL' <<< "$OUT" && return 1
  [[ "$(grep -c 'CHECK OK' <<< "$OUT")" -eq "$1" ]] || return 1
  grep -q "$2" <<< "$OUT"
}
marker() { grep -o "$1=[0-9]*" <<< "$OUT" | head -1 | cut -d= -f2; }

# ---------------------------------------------------------------- SQL as an application login
ase_pod() {
  local sel
  sel="$(kubectl get deployment "$DEPLOY" -n "$NS" -o json | python3 -c 'import json,sys; l=json.load(sys.stdin)["spec"]["selector"]["matchLabels"]; print(",".join(f"{k}={v}" for k,v in sorted(l.items())))')"
  POD="$(kubectl get pods -n "$NS" -l "$sel" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}')"
  [[ -n "$POD" ]] || fail "no running ASE pod"
  REMOTE_DIR="/tmp/runshore-sj-$TS-$$"
  kubectl exec -n "$NS" "$POD" -c "$CONTAINER" -- sh -c 'mkdir -m 700 -p "$1" && chown sybase:sybase "$1"' _ "$REMOTE_DIR"
}
# run_as <login> <secret> <file> <yes|no retserverror>: sets AOUT and ARC. Password: Secret -> stdin -> 0600 file in the pod.
run_as() {
  local login="$1" secret="$2" f="$3" rse=""; [[ "$4" == yes ]] && rse="--retserverror"
  [[ -n "${POD:-}" ]] || ase_pod
  local rsql="$REMOTE_DIR/$(basename "$f")" rpw="$REMOTE_DIR/login.pw"
  kubectl cp "$f" "$NS/$POD:$rsql" -c "$CONTAINER" >/dev/null
  secret_value "$secret" password |
    kubectl exec -i -n "$NS" "$POD" -c "$CONTAINER" -- sh -c 'umask 077; cat > "$1"; chown sybase:sybase "$1" "$2"; chmod 600 "$1" "$2"' _ "$rpw" "$rsql"
  echo "+ isql $rse -U$login -D runshore_app -i $(basename "$f")   (password from Secret $secret, not shown)"
  set +e
  AOUT="$(kubectl exec -n "$NS" "$POD" -c "$CONTAINER" -- su - sybase -c "export LANG=C LC_ALL=C; export INCLUDE=\"\${INCLUDE:-}\" LIB=\"\${LIB:-}\" LD_LIBRARY_PATH=\"\${LD_LIBRARY_PATH:-}\"; . $PROFILE >/dev/null 2>&1; $ISQL $rse -w250 -U$login -P\"\$(cat $rpw)\" -SSYBASE -Drunshore_app -i $rsql" 2>&1)"
  ARC=$?
  set -e
  kubectl exec -n "$NS" "$POD" -c "$CONTAINER" -- rm -f "$rpw" "$rsql" >/dev/null 2>&1 || true
  printf '%s\n' "$AOUT"
}
aval() { grep -o "$1=[0-9]*" <<< "$AOUT" | head -1 | cut -d= -f2; }

# ---------------------------------------------------------------- SQL as administrator in master
# For what runshore_app needs before it exists (devices, the database, leftover logins).
# Login from Secret platform-sybase-credentials -> stdin -> 0600 file in the pod (never on
# this Mac's command line, never printed); removed straight after.
ADMIN_SECRET="platform-sybase-credentials"
# run_master <file> <label> [quiet]: sets OUT and SQL_OK (1/0)
run_master() {
  local f="$1" label="$2" quiet="${3:-}" rc
  [[ -n "${POD:-}" ]] || ase_pod
  local rsql="$REMOTE_DIR/$(basename "$f")" rpw="$REMOTE_DIR/admin.pw"
  kubectl cp "$f" "$NS/$POD:$rsql" -c "$CONTAINER" >/dev/null 2>&1
  { secret_value "$ADMIN_SECRET" username; echo; secret_value "$ADMIN_SECRET" password; } |
    kubectl exec -i -n "$NS" "$POD" -c "$CONTAINER" -- sh -c 'umask 077; cat > "$1"; chown sybase:sybase "$1" "$2"; chmod 600 "$1" "$2"' _ "$rpw" "$rsql" >/dev/null 2>&1
  [[ -n "$quiet" ]] || echo "+ isql -U<admin> -D master -i $(basename "$f")   (login from Secret $ADMIN_SECRET, not shown)"
  set +e
  OUT="$(kubectl exec -n "$NS" "$POD" -c "$CONTAINER" -- su - sybase -c "export LANG=C LC_ALL=C; export INCLUDE=\"\${INCLUDE:-}\" LIB=\"\${LIB:-}\" LD_LIBRARY_PATH=\"\${LD_LIBRARY_PATH:-}\"; . $PROFILE >/dev/null 2>&1; $ISQL -b -w250 -U\"\$(sed -n 1p $rpw)\" -P\"\$(sed -n 2p $rpw)\" -SSYBASE -Dmaster -i $rsql" 2>&1)"
  rc=$?
  set -e
  kubectl exec -n "$NS" "$POD" -c "$CONTAINER" -- rm -f "$rpw" "$rsql" >/dev/null 2>&1 || true
  [[ -n "$quiet" ]] || printf '%s\n' "$OUT"
  SQL_OK=1
  (( rc == 0 )) || { [[ -n "$quiet" ]] || echo "[CHECK] $label: isql exit code $rc"; SQL_OK=0; }
  grep -Eq '^Msg [0-9]+, Level (1[1-9]|[2-9][0-9])' <<< "$OUT" && { [[ -n "$quiet" ]] || echo "[CHECK] $label: ASE error lines present"; SQL_OK=0; }
  return 0
}
# wait_ase_sql <seconds>: after an ASE restart, wait until it answers SQL again
wait_ase_sql() {
  local limit="$1" t=0
  POD=""; REMOTE_DIR=""
  echo "+ wait until ASE answers SQL (up to ${limit} s)"
  while (( t < limit )); do
    if ase_pod_quiet && run_master "$SQLD/ase_ping.sql" "ping" quiet && (( SQL_OK == 1 )) && grep -q 'ASE_PING=1' <<< "$OUT"; then
      echo "[OK] ASE answers SQL (pod $POD, after ${t} s)"; return 0
    fi
    POD=""; REMOTE_DIR=""; sleep 10; t=$((t + 10))
  done
  fail "ASE did not answer SQL within ${limit} s"
}
ase_pod_quiet() {   # like ase_pod, but returns 1 instead of failing while the pod is still starting
  local sel
  sel="$(kubectl get deployment "$DEPLOY" -n "$NS" -o json 2>/dev/null | python3 -c 'import json,sys; l=json.load(sys.stdin)["spec"]["selector"]["matchLabels"]; print(",".join(f"{k}={v}" for k,v in sorted(l.items())))' 2>/dev/null)" || return 1
  POD="$(kubectl get pods -n "$NS" -l "$sel" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
  [[ -n "$POD" ]] || return 1
  REMOTE_DIR="/tmp/runshore-sj-$TS-$$"
  kubectl exec -n "$NS" "$POD" -c "$CONTAINER" -- sh -c 'mkdir -m 700 -p "$1" && chown sybase:sybase "$1"' _ "$REMOTE_DIR" >/dev/null 2>&1
}
# ---------------------------------------------------------------- login + Secret state machine
# ensure_login <login> <secret> <component> <check_sql>
#   missing/missing: generate 30-char password (ASE maximum), create Secret, create login
#   exists /exists : reuse (a Secret password longer than 30 is shortened to what ASE stored)
#   exists /missing: STOP, the password is never reset
#   missing/exists : create the login with the Secret's password
ensure_login() {
  local login="$1" secret="$2" comp="$3" check="$4" le se pwf="$WORK/$1.pw"
  run_sql "$check" "login check"; (( SQL_OK == 1 )) || fail "could not read the login state"
  le="$(marker LOGIN_EXISTS)"
  if secret_exists "$secret"; then se=1; else se=0; fi
  echo "[INFO] login $login: $([[ "$le" == 1 ]] && echo exists || echo missing); Secret $secret: $([[ $se == 1 ]] && echo exists || echo missing)"
  case "$le/$se" in
    1/0) fail "login $login exists but Secret $secret does not; the existing password is never reset";;
    0/0) head -c 15 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$pwf"
         [[ "$(wc -c < "$pwf" | tr -d ' ')" -eq 30 ]] || fail "password generation failed"
         echo "+ kubectl create secret generic $secret -n $NS --from-literal=username=$login --from-file=password=<temp file, not shown>"
         kubectl create secret generic "$secret" -n "$NS" --from-literal=username="$login" --from-file=password="$pwf" >/dev/null
         run kubectl label secret "$secret" -n "$NS" app.kubernetes.io/part-of=runshore "app.kubernetes.io/component=$comp" --overwrite
         echo "[OK] Secret $secret created (password generated, not shown)";;
    *)   [[ "$(secret_value "$secret" username)" == "$login" ]] || fail "Secret $secret username is not $login"
         secret_value "$secret" password > "$pwf"
         if (( $(wc -c < "$pwf" | tr -d ' ') > 30 )); then
           head -c 30 "$pwf" > "$pwf.30" && mv "$pwf.30" "$pwf"
           echo "+ kubectl apply Secret $secret with the first 30 password characters (what ASE stored; not shown)"
           kubectl create secret generic "$secret" -n "$NS" --from-literal=username="$login" --from-file=password="$pwf" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
           run kubectl label secret "$secret" -n "$NS" app.kubernetes.io/part-of=runshore "app.kubernetes.io/component=$comp" --overwrite
         fi
         echo "[OK] Secret $secret reused";;
  esac
  if [[ "$le" == 0 ]]; then
    local psql="$WORK/create_$login.sql"
    python3 - "$pwf" "$psql" "$login" <<'PY'
import sys, re
pw, out, login = open(sys.argv[1]).read(), sys.argv[2], sys.argv[3]
if not re.fullmatch(r"[0-9A-Za-z]{8,30}", pw):
    sys.exit("[FAIL] the password in the Secret must be 8-30 letters/digits (ASE limit)")
open(out, "w").write(
"if db_name() != 'runshore_app'\nbegin\n    raiserror 20000 'must run in runshore_app'\n    select syb_quit()\nend\ngo\n"
f"if not exists (select 1 from master..syslogins where name = '{login}')\n"
f"    exec master..sp_addlogin '{login}', '{pw}', 'runshore_app'\ngo\n")
PY
    echo "[INFO] creating login $login (temporary SQL with the password, removed straight away)"
    run_sql "$psql" "create login"; rm -f "$psql"
    grep -q 'Using only the first' <<< "$OUT" && SQL_OK=0
    (( SQL_OK == 1 )) || fail "login creation failed; the Secret is kept, so a rerun uses the same password"
  fi
  rm -f "$pwf"
}
