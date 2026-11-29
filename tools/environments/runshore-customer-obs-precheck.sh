#!/usr/bin/env bash
###############################################################################
# tools/environments/runshore-customer-obs-precheck.sh
# WHERE TO RUN: the Mac (Terminal). READ ONLY: lists and tests, changes nothing.
#
# Before customer databases can be registered with New Relic and Splunk, this checks
# what that work will rely on:
#   1. cluster      minikube answers
#   2. New Relic    namespace, integrations ConfigMap (keys), agent DaemonSet, licence Secret
#                   (name only), nri-db Sybase image and Deployments
#   3. Splunk       namespace, pods, HEC Secrets (names only), metrics index present?
#   4. network      can pods reach the laptop's database ports (TCP only, no login)?
#   5. records      the customer databases RunShore holds (no passwords; password file present?)
#   6. images       OpenTelemetry collector image available in minikube?
# Output is saved to logs/environments/ and copied to the clipboard.
###############################################################################
set -uo pipefail
REPO="$HOME/runshore-v2"; cd "$REPO" || { echo "[FAIL] run this on the Mac"; exit 1; }
LOG_DIR="$REPO/logs/environments"; mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/customer-obs-precheck-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG") 2>&1
finish() { echo; echo "Log: ${LOG#$REPO/}"; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to the clipboard)"; }
trap finish EXIT
show() { echo "+ $*"; }
K() { show "kubectl $*"; kubectl --request-timeout=15s "$@" 2>&1 | sed 's/^/    /'; }
LAPTOP="${RS_LAPTOP_IP:-192.168.0.120}"

echo "== Customer observability pre-check (read only) == $(date '+%Y-%m-%d %H:%M:%S %Z')"
echo "   Where: Mac. Laptop address used for the network test: $LAPTOP"

echo; echo "== 1/6 Cluster =="
show "kubectl config current-context"; kubectl config current-context
K get --raw=/readyz

echo; echo "== 2/6 New Relic =="
K get ns newrelic
show "kubectl get configmap newrelic-bundle-nrk8s-integrations-cfg -n newrelic   (keys only)"
kubectl get configmap newrelic-bundle-nrk8s-integrations-cfg -n newrelic -o go-template='{{range $k,$v := .data}}    {{$k}}{{"\n"}}{{end}}' 2>&1
K get daemonset -n newrelic
K get deploy -n newrelic -o wide
show "kubectl get secret -A | grep -i -E 'newrelic|license'   (names only)"
kubectl get secret -A --no-headers 2>/dev/null | awk '{print $1"/"$2}' | grep -i -E 'newrelic|license' | sed 's/^/    /'
show "minikube image ls | grep -i -E 'nri-db|nri-'"
minikube image ls 2>/dev/null | grep -i -E 'nri-db|nri-' | sed 's/^/    /' || echo "    (none)"

echo; echo "== 3/6 Splunk =="
show "kubectl get ns | grep -i splunk"; kubectl get ns --no-headers 2>/dev/null | grep -i splunk | sed 's/^/    /' || echo "    (no splunk namespace)"
SNS="$(kubectl get ns --no-headers 2>/dev/null | awk '{print $1}' | grep -i splunk | head -1)"
if [ -n "$SNS" ]; then
  K get pods,svc -n "$SNS" -o wide
  SPOD="$(kubectl get pods -n "$SNS" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
  if [ -n "$SPOD" ]; then
    show "kubectl exec -n $SNS $SPOD -- ls /opt/splunk/var/lib/splunk   (index folders; looking for a metrics index)"
    kubectl exec -n "$SNS" "$SPOD" -- sh -c 'ls /opt/splunk/var/lib/splunk 2>/dev/null' 2>&1 | tr '\n' ' ' | sed 's/^/    /'; echo
    show "kubectl exec -n $SNS $SPOD -- grep -l datatype.*metric (indexes.conf files)"
    kubectl exec -n "$SNS" "$SPOD" -- sh -c 'grep -rl "datatype *= *metric" /opt/splunk/etc 2>/dev/null | head -5' 2>&1 | sed 's/^/    /'
  fi
fi
show "kubectl get secret -A | grep -i hec   (names only)"
kubectl get secret -A --no-headers 2>/dev/null | awk '{print $1"/"$2}' | grep -i hec | sed 's/^/    /'

echo; echo "== 4/6 Network: pods -> laptop $LAPTOP (TCP only) =="
for pick in "pmm app.kubernetes.io/component=pmm-server" "newrelic app.kubernetes.io/name=newrelic-infrastructure" "${SNS:-splunk} -"; do
  ns="${pick%% *}"; sel="${pick#* }"
  if [ "$sel" = "-" ]; then pod="$(kubectl get pods -n "$ns" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
  else pod="$(kubectl get pods -n "$ns" -l "$sel" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"; fi
  [ -n "$pod" ] || pod="$(kubectl get pods -n "$ns" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
  [ -n "$pod" ] || { echo "    $ns: no running pod"; continue; }
  for port in 3307 5432 27017 5000; do
    show "kubectl exec -n $ns $pod -- (bash /dev/tcp or nc) $LAPTOP:$port"
    r="$(kubectl exec -n "$ns" "$pod" -- sh -c "if command -v bash >/dev/null 2>&1; then timeout 5 bash -c '</dev/tcp/$LAPTOP/$port' && echo open || echo closed; elif command -v nc >/dev/null 2>&1; then nc -z -w 5 $LAPTOP $port && echo open || echo closed; else echo 'no bash/nc in pod'; fi" 2>&1 | tail -1)"
    echo "    $ns $pod -> $LAPTOP:$port : $r"
  done
done

echo; echo "== 5/6 Customer database records (no passwords) =="
show "python3 read shared/runtime/observe/customer-databases.json"
python3 - <<'PY'
import json, os
p = "shared/runtime/observe/customer-databases.json"
try:
    data = json.load(open(p))
except Exception as e:
    print("    cannot read", p, ":", e); raise SystemExit
rows = data if isinstance(data, list) else data.get("databases", data)
for r in rows:
    sec = os.path.join("shared/secrets/runtime/observe", r.get("name","") + ".env")
    print("    %-16s engine=%-10s host=%s port=%s user=%s registered=%s password_file=%s" % (
        r.get("name"), r.get("engine"), r.get("host"), r.get("port"), r.get("user"),
        r.get("registered"), "present" if os.path.exists(sec) else "MISSING"))
PY

echo; echo "== 6/6 Images =="
show "minikube image ls | grep -i -E 'opentelemetry|otel|splunk'"
minikube image ls 2>/dev/null | grep -i -E 'opentelemetry|otel|splunk' | sed 's/^/    /' || echo "    (none)"
echo; echo "[DONE] read only -- nothing was changed"
