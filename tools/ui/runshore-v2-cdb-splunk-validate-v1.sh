#!/usr/bin/env bash
# =============================================================================
# runshore-v2-cdb-splunk-validate-v1.sh
# RUN ON: Mac (reaches minikube with kubectl).
# Splunk Register failed on every database at "the collector rejects its config": the check used
# `kubectl run -i --rm`, which times out ("timed out waiting for the condition") when the image is
# slow to pull or the validate finishes before kubectl attaches. Not a config error.
#   1. Backs up lib/sp_customer.sh; sp_validate now starts the check pod, waits up to 240 s for it to
#      finish, reads its log, deletes it. Not finished -> says why (pod phase / image pull reason).
#      bash -n; failure restores the file.
#   2. Runs the NEW sp_validate (sourced from the repo) on a MySQL-shaped config with dummy values.
#      Temporary pod only; changes nothing else.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/cdb-splunk-validate-v1-$TS.log"; mkdir -p "$(dirname "$LOG")"
F=observability/splunk/registration/remote/lib/sp_customer.sh
BACKUP="$REPO/logs/backups/cdb-splunk-validate-v1-$TS"
exec > >(tee "$LOG") 2>&1
OK=0; APPLIED=0
on_exit() {
  if [ "$APPLIED" = 1 ] && [ "$OK" = 0 ]; then echo; echo "=== FAILED: restoring ==="; cp -p "$BACKUP/$F" "$REPO/$F" && echo "  restored $F"; fi
  echo; echo "Log: ${LOG#$REPO/}"
  sleep 1; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"
}
trap on_exit EXIT

echo "=== 1. sp_validate: run the check pod, wait, read its log ==="
if grep -q 'runshore-splunk-validate-wait' "$REPO/$F"; then
  echo "  already installed"
else
  mkdir -p "$BACKUP/$(dirname "$F")"; cp -p "$REPO/$F" "$BACKUP/$F"; echo "  backed up $F"
  APPLIED=1
  echo "+ python3: replace sp_validate() in $F"
  python3 - "$REPO/$F" <<'PY'
import sys, re
p = sys.argv[1]; s = open(p).read()
m = re.search(r'^sp_validate\(\) \{.*?^\}\n', s, re.S | re.M)
if not m: sys.exit("  sp_validate() not found")
new = r'''sp_validate() {  # runshore-splunk-validate-wait: the collector image checks the config before anything starts
  local pod="${RES}-splunk-check-$$" phase="" why="" out i
  show "kubectl run $pod --image=$OTEL_IMAGE -- validate --config=env:OTEL_CFG; wait for it to finish; kubectl logs; kubectl delete pod"
  K delete pod "$pod" -n "$SP_NS" --ignore-not-found >/dev/null 2>&1
  K run "$pod" -n "$SP_NS" --restart=Never --image="$OTEL_IMAGE" --image-pull-policy=IfNotPresent \
    --env="OTEL_CFG=$1" --env=SPLUNK_HEC_TOKEN=x --env=DB_PASSWORD=x -- validate --config=env:OTEL_CFG >/dev/null 2>&1 \
    || { fail "could not start the config check pod in $SP_NS"; finish; }
  for i in $(seq 1 120); do
    phase="$(K get pod "$pod" -n "$SP_NS" -o jsonpath='{.status.phase}' 2>/dev/null)"
    case "$phase" in Succeeded|Failed) break;; esac
    sleep 2
  done
  why="$(K get pod "$pod" -n "$SP_NS" -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}' 2>/dev/null)"
  out="$(K logs "$pod" -n "$SP_NS" 2>&1)"
  K delete pod "$pod" -n "$SP_NS" --wait=false >/dev/null 2>&1
  case "$phase" in
    Succeeded) pass "collector config is valid (checked by $OTEL_IMAGE)";;
    Failed) fail "the collector rejects its config (its message below)"
            printf '%s\n' "$out" | tail -8 | sed -E 's/(password|PASSWORD|token|TOKEN)[=:" ]+[^ ,"]*/\1=***/g; s/^/CHECK FAIL collector: /'; finish;;
    *) fail "the config check did not finish within 240 s (pod ${phase:-not found}${why:+, $why}; image $OTEL_IMAGE)"; finish;;
  esac
}
'''
s = s[:m.start()] + new + s[m.end():]
open(p, "w").write(s); print("  replaced sp_validate()")
PY
  echo "+ bash -n $F"; bash -n "$REPO/$F"
fi
OK=1

echo; echo "=== 2. Try the new check (temporary pod, removed after) ==="
CFG='receivers:
  mysql:
    endpoint: "192.0.2.10:3307"
    username: "runshore_monitor"
    password: ${env:DB_PASSWORD}
    collection_interval: 60s
    tls:
      insecure: false
      insecure_skip_verify: true
processors:
  batch: {}
exporters:
  splunk_hec:
    token: ${env:SPLUNK_HEC_TOKEN}
    endpoint: "https://splunk.example:8088/services/collector"
    index: "runshore_check"
    tls:
      insecure_skip_verify: true
service:
  pipelines:
    metrics:
      receivers: [mysql]
      processors: [batch]
      exporters: [splunk_hec]'
echo "+ (R=repo; . $F; RES=runshore-probe; sp_validate <mysql-shaped config>)"
( R="$REPO"; . "$REPO/$F"; RES=runshore-probe; sp_validate "$CFG"; finish ) 2>&1 | sed 's/^/  /' || true
echo
echo "If that says PASS: Register Splunk again (one database first) and paste the panel's lines."
