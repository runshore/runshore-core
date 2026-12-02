#!/usr/bin/env bash
# =============================================================================
# runshore-v2-otel-image-load-v2.sh
# RUN ON: Mac. Splunk Register fails: minikube cannot pull otel/opentelemetry-collector-contrib:0.115.0
# and Docker Hub says that tag does not exist ("manifest unknown").
#   1. Picks the first image that works, in this order:
#        otel/opentelemetry-collector-contrib:0.116.1   (already used by the platform's own collectors)
#        ghcr.io/open-telemetry/opentelemetry-collector-releases/opentelemetry-collector-contrib:0.116.1
#      (in minikube already -> used as is; else docker pull + minikube image load)
#   2. Backs up lib/sp_customer.sh and sets OTEL_IMAGE to that image (all four engines use it). bash -n.
#   3. Runs the Splunk config check (temporary pod). FAIL -> lib file restored.
# Idempotent. Output copied with pbcopy.
# =============================================================================
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/environments/otel-image-load-v2-$TS.log"; mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
F=observability/splunk/registration/remote/lib/sp_customer.sh
BACKUP="$REPO/logs/backups/otel-image-load-v2-$TS"
CANDIDATES=(otel/opentelemetry-collector-contrib:0.116.1 ghcr.io/open-telemetry/opentelemetry-collector-releases/opentelemetry-collector-contrib:0.116.1)
run() { echo "+ $*"; "$@"; }
CHANGED=0
done_() {
  if [ "${1:-0}" != 0 ] && [ "$CHANGED" = 1 ]; then cp -p "$BACKUP/$F" "$REPO/$F" && echo "  restored $F"; fi
  echo; echo "Log: ${LOG#$REPO/}"; sleep 1; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; exit "${1:-0}"
}

echo "=== 1. Find a collector image that works ==="
IMG=""
echo "+ minikube image ls"
INMK="$(minikube image ls 2>/dev/null)"
for c in "${CANDIDATES[@]}"; do
  if printf '%s\n' "$INMK" | grep -q "${c#docker.io/}$"; then echo "  $c: already in minikube"; IMG="$c"; break; fi
done
if [ -z "$IMG" ]; then
  for c in "${CANDIDATES[@]}"; do
    if run docker pull "$c"; then IMG="$c"; break; fi
    echo "  not available: $c"
  done
  [ -n "$IMG" ] || { echo "  none of the images could be pulled (messages above)"; done_ 1; }
  echo "  (loading into minikube takes a minute or two)"
  run minikube image load "$IMG" || { echo "  minikube image load failed"; done_ 1; }
fi
echo "  using: $IMG"

echo; echo "=== 2. Splunk adapters use $IMG ==="
CUR="$(sed -n 's/^OTEL_IMAGE="\${SPLUNK_OTEL_IMAGE:-\(.*\)}"$/\1/p' "$REPO/$F")"
echo "  current: ${CUR:-not found}"
if [ "$CUR" = "$IMG" ]; then
  echo "  already set"
else
  [ -n "$CUR" ] || { echo "  OTEL_IMAGE line not found in $F"; done_ 1; }
  mkdir -p "$BACKUP/$(dirname "$F")"; cp -p "$REPO/$F" "$BACKUP/$F"; echo "  backed up $F"
  CHANGED=1
  echo "+ python3: OTEL_IMAGE default -> $IMG"
  python3 - "$REPO/$F" "$CUR" "$IMG" <<'PY'
import sys
p,cur,img=sys.argv[1:]; s=open(p).read()
old='OTEL_IMAGE="${SPLUNK_OTEL_IMAGE:-'+cur+'}"'
if s.count(old)!=1: sys.exit("  anchor not found once")
open(p,"w").write(s.replace(old,'OTEL_IMAGE="${SPLUNK_OTEL_IMAGE:-'+img+'}"')); print("  edited")
PY
  [ $? = 0 ] || done_ 1
  run bash -n "$REPO/$F" || done_ 1
fi

echo; echo "=== 3. Splunk config check (temporary pod, removed after) ==="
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
OUT="$( ( R="$REPO"; . "$REPO/$F"; RES=runshore-probe; sp_validate "$CFG"; finish ) 2>&1 )"
printf '%s\n' "$OUT" | sed 's/^/  /'
printf '%s\n' "$OUT" | grep -q '^RESULT=OK' || done_ 1
echo
echo "PASS. Next: Customer -> Databases -> P/N/S -> tick Splunk -> Apply (one database first), paste the panel lines."
done_ 0
