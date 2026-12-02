#!/usr/bin/env bash
# =============================================================================
# runshore-v2-cdb-splunk-errors-v1.sh
# RUN ON: Mac (reaches minikube with kubectl).
# Splunk Register fails at "the collector rejects its config" and its message is swallowed
# (indented lines; the panel keeps only CHECK lines).
#   1. Backs up lib/sp_customer.sh; collector validate output and collector log lines become
#      CHECK FAIL lines (secrets masked). bash -n; failure restores the file.
#   2. Runs the same validate the adapter runs (temporary pod, removed after) with a MySQL-shaped
#      config and dummy values, and prints the collector's own message. Changes nothing else.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/cdb-splunk-errors-v1-$TS.log"; mkdir -p "$(dirname "$LOG")"
F=observability/splunk/registration/remote/lib/sp_customer.sh
BACKUP="$REPO/logs/backups/cdb-splunk-errors-v1-$TS"
exec > >(tee "$LOG") 2>&1
OK=0; APPLIED=0
on_exit() {
  if [ "$APPLIED" = 1 ] && [ "$OK" = 0 ]; then echo; echo "=== FAILED: restoring ==="; cp -p "$BACKUP/$F" "$REPO/$F" && echo "  restored $F"; fi
  echo; echo "Log: ${LOG#$REPO/}"
  sleep 1; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"
}
trap on_exit EXIT

echo "=== 1. Show the collector's message as CHECK lines ==="
if grep -q 'CHECK FAIL collector: ' "$REPO/$F"; then
  echo "  already installed"
else
  mkdir -p "$BACKUP/$(dirname "$F")"; cp -p "$REPO/$F" "$BACKUP/$F"; echo "  backed up $F"
  APPLIED=1
  echo "+ python3: line 108 and sp_logs -> CHECK FAIL lines (masked)"
  python3 - "$REPO/$F" <<'PY'
import sys
p=sys.argv[1]; s=open(p).read()
pairs=[("printf '%s\\n' \"$out\" | tail -5 | sed 's/^/    /'; finish; fi",
        "printf '%s\\n' \"$out\" | tail -8 | sed -E 's/(password|PASSWORD|token|TOKEN)[=:\" ]+[^ ,\"]*/\\1=***/g; s/^/CHECK FAIL collector: /'; finish; fi"),
       ("s/(password|PASSWORD|token|TOKEN)[=:\" ]+[^ ,\"]*/\\1=***/g; s/^/    /'; }",
        "s/(password|PASSWORD|token|TOKEN)[=:\" ]+[^ ,\"]*/\\1=***/g; s/^/CHECK FAIL collector log: /'; }")]
for old,new in pairs:
    if s.count(old)!=1: sys.exit("  anchor not found exactly once: "+old[:50])
    s=s.replace(old,new)
open(p,"w").write(s); print("  edited", p.split("runshore-v2/")[-1])
PY
  echo "+ bash -n $F"; bash -n "$REPO/$F"
fi
OK=1

echo; echo "=== 2. The collector's own message (temporary pod, removed after) ==="
IMG="$(sed -n 's/^OTEL_IMAGE="\${SPLUNK_OTEL_IMAGE:-\(.*\)}"$/\1/p' "$REPO/$F")"; IMG="${IMG:-otel/opentelemetry-collector-contrib:0.115.0}"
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
echo "+ kubectl run runshore-otel-check-$$ -n splunk --rm -i --restart=Never --image=$IMG -- validate --config=env:OTEL_CFG"
set +e
kubectl run "runshore-otel-check-$$" -n splunk --rm -i --quiet --restart=Never --image="$IMG" \
  --env="OTEL_CFG=$CFG" --env=SPLUNK_HEC_TOKEN=x --env=DB_PASSWORD=x -- validate --config=env:OTEL_CFG 2>&1 | tail -15 | sed 's/^/  /'
echo "  exit code: ${PIPESTATUS[0]}"
set -e
echo
echo "Next: Register Splunk again for one database; the panel now shows the collector's message"
echo "as CHECK FAIL lines. Paste this output (on your clipboard)."
