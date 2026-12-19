#!/usr/bin/env bash
# observability/newrelic/registration/remote/mongodb/customer_db.sh   (runshore-cdb-tools)
# Registers a CUSTOMER MongoDB database with New Relic, as DEMO does (kubernetes/mongodb/register.sh):
# a Percona mongodb_exporter (its own Deployment, Service and login Secret, all named <owner>-<name>-...) whose
# Service carries newrelic.com/scrape=true, so New Relic's nri-prometheus collects it. nri-prometheus is
# switched on with DEMO's exact settings if it is not on yet. TLS is used (as the PMM adapter does).
# Usage: customer_db.sh test|register|unregister|monitor   (inputs and output: lib/nr_customer.sh)
set -u
ACTION="${1:-}"
case "$ACTION" in test|register|unregister|monitor) ;; *) echo "usage: $0 test|register|unregister|monitor"; echo "RESULT=FAIL"; exit 2;; esac
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
. "$R/observability/newrelic/registration/remote/lib/nr_customer.sh"
nr_inputs
EXP="${RES}-mongodb-exporter"; SEC="${RES}-mongodb-login"; EXP_PORT=9216
EXP_IMAGE="${MONGODB_EXPORTER_IMAGE:-percona/mongodb_exporter:0.47}"
NR_RELEASE="${NEWRELIC_RELEASE:-newrelic-bundle}"

exporter_up() {  # mongodb_up from the exporter, through the API server's service proxy (no port-forward)
  K get --raw "/api/v1/namespaces/$NR_NS/services/$EXP:$EXP_PORT/proxy/metrics" 2>/dev/null \
    | awk '/^mongodb_up(\{[^}]*\})?[ \t]/ {print $NF; exit}'
}

if [ "$ACTION" = monitor ]; then
  if K get deployment "$EXP" -n "$NR_NS" >/dev/null 2>&1; then
    up="$(exporter_up)"
    pass "$CDB_NAME has its MongoDB exporter in New Relic ($EXP)"
    [ "${up%%.*}" = 1 ] && pass "exporter reads the database (mongodb_up = 1)" || warn "exporter reports mongodb_up = ${up:-no value}"
    nr_monitor_json true "mongodb_exporter + nri-prometheus"
  else
    fail "$CDB_NAME is not registered with New Relic"; nr_monitor_json false "mongodb_exporter + nri-prometheus"
  fi
  finish
fi
nr_check_newrelic
if [ "$ACTION" = unregister ]; then
  show "kubectl delete deployment,service $EXP and secret $SEC -n $NR_NS --ignore-not-found"
  K delete deployment "$EXP" -n "$NR_NS" --ignore-not-found --wait=true >/dev/null 2>&1 \
    && K delete service "$EXP" -n "$NR_NS" --ignore-not-found >/dev/null 2>&1 \
    && K delete secret "$SEC" -n "$NR_NS" --ignore-not-found >/dev/null 2>&1 \
    && pass "MongoDB exporter for $CDB_NAME removed" || fail "could not remove the MongoDB exporter for $CDB_NAME"
  nr_state_remove
  finish
fi
nr_net_check
[ "$ACTION" = test ] && finish
[ "$FAILS" -eq 0 ] || finish

# 1. login Secret: python reads the stored password and writes the manifest to kubectl on stdin
show "kubectl apply -f - (Secret $SEC: MONGODB_USER, MONGODB_PASSWORD; password from its file, not shown)"
python3 - "$CDB_SECRET_FILE" "$SEC" "$NR_NS" "$CDB_USER" "$CDB_NAME" <<'PY' | K apply -f - >/dev/null
import base64, json, sys
f, name, ns, user, db = sys.argv[1:6]
enc = next((l.split("=", 1)[1].strip() for l in open(f, encoding="utf-8") if l.startswith("CUSTOMER_DB_PASS_B64=")), "")
if not enc:
    sys.exit("password file has no password")
b = lambda s: base64.b64encode(s.encode()).decode()
print(json.dumps({"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
  "metadata": {"name": name, "namespace": ns, "labels": {"runshore.io/customer-db": db}},
  "data": {"MONGODB_USER": b(user), "MONGODB_PASSWORD": enc}}))
PY
rc=("${PIPESTATUS[@]}")
[ "${rc[0]}" = 0 ] && [ "${rc[1]}" = 0 ] && pass "login Secret $SEC in place" || { fail "could not create the login Secret $SEC"; finish; }

# 2. exporter Deployment + Service (DEMO's spec; a single customer server: directConnection, no replica-set collectors)
show "kubectl apply -f - (Deployment + Service $EXP, image $EXP_IMAGE, Service label newrelic.com/scrape=true)"
cat <<EOF_M | K apply -f - >/dev/null
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ${EXP}
  namespace: ${NR_NS}
  labels: {app.kubernetes.io/name: ${EXP}, app.kubernetes.io/component: mongodb-exporter, runshore.io/customer-db: ${CDB_NAME}}
spec:
  replicas: 1
  selector: {matchLabels: {app.kubernetes.io/name: ${EXP}}}
  template:
    metadata:
      labels: {app.kubernetes.io/name: ${EXP}, app.kubernetes.io/component: mongodb-exporter, runshore.io/customer-db: ${CDB_NAME}}
    spec:
      containers:
        - name: mongodb-exporter
          image: ${EXP_IMAGE}
          imagePullPolicy: IfNotPresent
          args:
            - --mongodb.uri=mongodb://${HOST}:${CDB_PORT}/admin?authSource=admin&tls=true&tlsInsecure=true&directConnection=true
            - --collector.diagnosticdata
            - --collector.dbstats
            - --web.listen-address=:${EXP_PORT}
            - --log.level=info
          env:
            - {name: MONGODB_USER, valueFrom: {secretKeyRef: {name: ${SEC}, key: MONGODB_USER}}}
            - {name: MONGODB_PASSWORD, valueFrom: {secretKeyRef: {name: ${SEC}, key: MONGODB_PASSWORD}}}
          ports: [{name: metrics, containerPort: ${EXP_PORT}, protocol: TCP}]
          readinessProbe: {tcpSocket: {port: metrics}, initialDelaySeconds: 5, periodSeconds: 10, timeoutSeconds: 5}
          livenessProbe: {tcpSocket: {port: metrics}, initialDelaySeconds: 15, periodSeconds: 20, timeoutSeconds: 5}
          resources: {requests: {cpu: 50m, memory: 64Mi}, limits: {cpu: 500m, memory: 512Mi}}
---
apiVersion: v1
kind: Service
metadata:
  name: ${EXP}
  namespace: ${NR_NS}
  labels: {app.kubernetes.io/name: ${EXP}, app.kubernetes.io/component: mongodb-exporter, newrelic.com/scrape: "true", runshore.io/customer-db: ${CDB_NAME}}
spec:
  selector: {app.kubernetes.io/name: ${EXP}}
  ports: [{name: metrics, port: ${EXP_PORT}, targetPort: metrics, protocol: TCP}]
EOF_M
[ "${PIPESTATUS[1]}" = 0 ] && pass "exporter Deployment and Service $EXP applied" || { fail "could not apply the exporter $EXP"; finish; }
show "kubectl rollout status deployment/$EXP -n $NR_NS --timeout=180s"
kubectl rollout status "deployment/$EXP" -n "$NR_NS" --timeout=180s >/dev/null 2>&1 && pass "exporter $EXP is running" || { fail "exporter $EXP did not start within 180 s"; K logs -n "$NR_NS" "deployment/$EXP" --tail=8 2>/dev/null | sed 's/^/    /'; finish; }

# 3. the exporter really reads the customer database
up=""; for _ in 1 2 3 4 5 6; do up="$(exporter_up)"; [ "${up%%.*}" = 1 ] && break; sleep 5; done
show "kubectl get --raw /api/v1/namespaces/$NR_NS/services/$EXP:$EXP_PORT/proxy/metrics | mongodb_up"
if [ "${up%%.*}" = 1 ]; then pass "exporter logs in and reads $HOST:$CDB_PORT (mongodb_up = 1)"
else fail "exporter cannot read $HOST:$CDB_PORT (mongodb_up = ${up:-no value}); last log lines below"; K logs -n "$NR_NS" "deployment/$EXP" --tail=8 2>/dev/null | sed -E 's#//[^@/]*@#//***@#g; s/^/    /'; finish; fi

# 4. nri-prometheus collects every Service labelled newrelic.com/scrape=true (switched on as DEMO does)
show "kubectl get pods -n $NR_NS -l app.kubernetes.io/name=nri-prometheus"
if [ -n "$(K get pods -n "$NR_NS" -l app.kubernetes.io/name=nri-prometheus --field-selector=status.phase=Running -o name 2>/dev/null)" ]; then
  pass "New Relic's nri-prometheus is running: it collects $EXP by its label"
else
  command -v helm >/dev/null 2>&1 || { fail "nri-prometheus is off and helm is not installed here to switch it on"; finish; }
  VALUES="$(mktemp)"
  cat > "$VALUES" <<'EOF_V'
nri-prometheus:
  enabled: true
  config:
    scrape_enabled_label: "newrelic.com/scrape"
    scrape_services: true
    scrape_endpoints: false
    scrape_duration: "30s"
    scrape_timeout: "25s"
    targets: []
    transformations:
      - description: "MongoDB: keep only the metrics the dashboards use"
        ignore_metrics:
          - prefixes:
              - mongodb_
            except:
              - mongodb_up
              - mongodb_ss_connections
              - mongodb_ss_opcounters
              - mongodb_ss_opLatencies
              - mongodb_ss_mem_resident
              - mongodb_ss_mem_virtual
              - mongodb_ss_network_bytesIn
              - mongodb_ss_network_bytesOut
              - mongodb_ss_network_numRequests
              - mongodb_ss_asserts
              - mongodb_ss_uptime
              - mongodb_ss_globalLock_currentQueue
              - mongodb_ss_globalLock_activeClients
              - mongodb_ss_metrics_document
              - mongodb_ss_metrics_cursor_open
              - mongodb_ss_wt_cache_bytes_currently_in_the_cache
              - mongodb_ss_wt_cache_maximum_bytes_configured
              - mongodb_members_
              - mongodb_dbstats_
EOF_V
  # Keep the chart version already installed: switching nri-prometheus on must not upgrade New Relic.
  show "helm list -n $NR_NS -f ^$NR_RELEASE\$ -o json   (chart version installed now)"
  CHART_VER="$(helm list -n "$NR_NS" -f "^${NR_RELEASE}\$" -o json 2>/dev/null | python3 -c '
import json,sys
try:
    d=json.load(sys.stdin); c=d[0]["chart"] if d else ""
    print(c.rsplit("-",1)[1] if "-" in c else "")
except Exception: print("")')"
  [ -n "$CHART_VER" ] || { fail "New Relic's helm release $NR_RELEASE was not found in $NR_NS (deployed some other way?)"; rm -f "$VALUES"; finish; }
  pass "New Relic chart installed: nri-bundle $CHART_VER (kept as it is)"
  show "helm upgrade --install $NR_RELEASE newrelic/nri-bundle --version $CHART_VER -n $NR_NS --reuse-values -f <DEMO's nri-prometheus settings> --wait --timeout=480s"
  HOUT="$(helm upgrade --install "$NR_RELEASE" newrelic/nri-bundle --version "$CHART_VER" --namespace "$NR_NS" --reuse-values -f "$VALUES" --wait --timeout=480s 2>&1)"
  if [ $? -eq 0 ]; then
    pass "nri-prometheus switched on (DEMO's settings); it collects $EXP by its label"
  else
    fail "could not switch on nri-prometheus: helm upgrade failed (its last lines below)"
    printf '%s\n' "$HOUT" | tail -6 | sed 's/^/    /'
  fi
  rm -f "$VALUES"
fi
[ "$FAILS" -eq 0 ] && nr_state_write mongodb
finish
