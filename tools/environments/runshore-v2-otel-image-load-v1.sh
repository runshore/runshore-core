#!/usr/bin/env bash
# =============================================================================
# runshore-v2-otel-image-load-v1.sh
# RUN ON: Mac. Splunk Register fails because minikube cannot pull the collector image
# (ImagePullBackOff on otel/opentelemetry-collector-contrib:0.115.0).
#   1. Already in minikube? -> nothing to load.
#   2. docker pull on the Mac, then minikube image load (the image goes straight into minikube).
#   3. Re-runs the Splunk config check (temporary pod) -> should say PASS.
# Idempotent. Changes no repo files. Output copied with pbcopy.
# =============================================================================
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/environments/otel-image-load-v1-$TS.log"; mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
F=observability/splunk/registration/remote/lib/sp_customer.sh
IMG="otel/opentelemetry-collector-contrib:0.115.0"
run() { echo "+ $*"; "$@"; }
done_() { echo; echo "Log: ${LOG#$REPO/}"; sleep 1; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; exit "${1:-0}"; }

echo "=== 1. Is $IMG already in minikube? ==="
echo "+ minikube image ls | grep opentelemetry-collector-contrib:0.115.0"
if minikube image ls 2>/dev/null | grep -q 'opentelemetry-collector-contrib:0.115.0'; then
  echo "  yes: already loaded"
else
  echo "  no"
  echo; echo "=== 2. Pull on the Mac and load into minikube ==="
  run docker pull "$IMG" || { echo "  docker pull failed (message above). Docker Desktop running? Docker Hub reachable?"; done_ 1; }
  echo "  (loading takes a minute or two)"
  run minikube image load "$IMG" || { echo "  minikube image load failed (message above)"; done_ 1; }
  echo "+ minikube image ls | grep opentelemetry-collector-contrib:0.115.0"
  minikube image ls | grep 'opentelemetry-collector-contrib:0.115.0' | sed 's/^/  /' || { echo "  still not in minikube"; done_ 1; }
fi

echo; echo "=== 3. Splunk config check again (temporary pod, removed after) ==="
echo "+ kubectl get pods -n splunk -o name | grep -- -splunk-check- | kubectl delete (leftover check pods)"
kubectl get pods -n splunk -o name 2>/dev/null | grep -- '-splunk-check-' | while read -r p; do kubectl delete -n splunk "$p" --wait=false; done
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
echo "+ (. $F; RES=runshore-probe; sp_validate <mysql-shaped config>)"
( R="$REPO"; . "$REPO/$F"; RES=runshore-probe; sp_validate "$CFG"; finish ) 2>&1 | sed 's/^/  /'
echo
echo "If that says PASS: Customer -> Databases -> P/N/S -> tick Splunk -> Apply (all four), and paste the panel lines."
done_ 0
