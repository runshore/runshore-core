#!/usr/bin/env bash
# observability/splunk/registration/remote/lib/sp_customer.sh   (runshore-cdb-splunk)
# Shared by every engine's Splunk customer_db.sh. Same contract as the PMM and New Relic adapters:
#   CHECK PASS|WARN|FAIL <text>   ADDRESS <host:port>   RESULT=OK|FAIL   MONITOR_JSON {...}
# Each customer database gets its own collector in Splunk's namespace (<owner>-<name>-splunk: Secret,
# ConfigMap, Deployment) that reads it with the monitoring account and sends metrics to Splunk's HEC,
# index <owner>_db_metrics (one metrics index and one HEC token per owner, guardrail G4).
# Read-only towards the customer database. Passwords and tokens are never put on a command line or printed.
SP_NS="${SPLUNK_NAMESPACE:-splunk}"
SP_SVC="${SPLUNK_SERVICE:-splunk-s1-standalone-service}"
SP_HEC="https://${SP_SVC}.${SP_NS}.svc.cluster.local:8088/services/collector"
SP_LIB="$R/observability/splunk/lib/ensure_splunk_hec_token.sh"
SP_STATE_DIR="$R/runtime/state/splunk-registration"
OTEL_IMAGE="${SPLUNK_OTEL_IMAGE:-otel/opentelemetry-collector-contrib:0.116.1}"
FAILS=0
pass()   { echo "CHECK PASS $*"; }
warn()   { echo "CHECK WARN $*"; }
fail()   { echo "CHECK FAIL $*"; FAILS=$((FAILS+1)); }
show()   { echo "  + $*"; }
finish() { [ "$FAILS" -eq 0 ] && echo "RESULT=OK" || echo "RESULT=FAIL"; exit 0; }
K()      { kubectl --request-timeout=20s "$@"; }

sp_inputs() {
  local v
  for v in CDB_NAME CDB_CUSTOMER CDB_PORT CDB_USER CDB_SECRET_FILE; do [ -n "${!v:-}" ] || { fail "missing input $v"; finish; }; done
  [[ "$CDB_NAME" =~ ^[a-z0-9][a-z0-9-]{1,40}$ ]] || { fail "invalid name"; finish; }
  [[ "$CDB_PORT" =~ ^[0-9]{1,5}$ ]] || { fail "invalid port"; finish; }
  HOST="${CDB_HOST:-}"
  [ -n "$HOST" ] || { fail "Splunk needs the database's address. Use Edit to set the host."; finish; }
  [[ "$HOST" =~ ^[A-Za-z0-9.:-]+$ ]] || { fail "invalid host"; finish; }
  [ -r "$CDB_SECRET_FILE" ] || { fail "the stored password file is missing or unreadable. Use Edit to enter the password again."; finish; }
  case "${CDB_OWNER:-customer}" in runshore) OWNER_TAG=demo;; inhouse) OWNER_TAG=inhouse;; *) OWNER_TAG=customer;; esac
  RES="${OWNER_TAG}-${CDB_NAME}"; DEP="${RES}-splunk"; SEC="${RES}-splunk-login"; CM="${RES}-splunk-config"
  [ $(( ${#DEP} + 17 )) -le 63 ] || { fail "the name $CDB_NAME is too long for Kubernetes resource names"; finish; }
  INDEX="${OWNER_TAG}_db_metrics"; TOKEN_NAME="${OWNER_TAG}_db_metrics_hec"
  LABEL_CUSTOMER="$(printf '%s' "$CDB_CUSTOMER" | tr -c 'A-Za-z0-9_-' '_' | cut -c1-60)"
  STATE_FILE="$SP_STATE_DIR/${RES}.json"
  echo "ADDRESS $HOST:$CDB_PORT"
}

sp_check_splunk() {
  show "kubectl get --raw /readyz"
  K get --raw=/readyz >/dev/null 2>&1 || { fail "Kubernetes is not answering."; finish; }
  show "kubectl get pods -n $SP_NS   (the Splunk standalone pod, Running)"
  SP_POD="$(K get pods -n "$SP_NS" --field-selector=status.phase=Running -o name 2>/dev/null | grep standalone | head -1 | sed 's#pod/##')"
  [ -n "$SP_POD" ] || { fail "Splunk is not running here. Start it in the Registration panel (Start Splunk) first."; finish; }
  pass "Splunk is running ($SP_POD)"
}

sp_net_check() {
  show "kubectl exec -n $SP_NS $SP_POD -- bash -c '</dev/tcp/$HOST/$CDB_PORT'"
  if K exec -n "$SP_NS" "$SP_POD" -- bash -c "timeout 6 bash -c '</dev/tcp/$HOST/$CDB_PORT'" >/dev/null 2>&1; then pass "Network: Splunk's cluster reaches $HOST:$CDB_PORT"
  else fail "Network: Splunk's cluster cannot reach $HOST:$CDB_PORT (firewall, port forward or the database is down)"; fi
}

# Splunk's admin password, found the way DEMO's registration finds it (never printed).
sp_admin_pw() { SPLUNK_NAMESPACE="$SP_NS" bash -c '. "$1" >/dev/null 2>&1; set +e; _discover_splunk_admin_auth >/dev/null 2>&1 && printf %s "$_splunk_admin_password"' _ "$SP_LIB"; }
# sp_rest <curl args>: management API (8089) inside the Splunk pod; the password goes on stdin.
sp_rest() { printf '%s\n' "$SP_PW" | K exec -i -n "$SP_NS" "$SP_POD" -- sh -c 'read -r P; curl -sk -u "admin:$P" "$@"' _ "$@"; }

sp_ensure_index() {
  SP_PW="$(sp_admin_pw)"
  [ -n "$SP_PW" ] || { fail "could not sign in to Splunk's management API (admin password not found in $SP_NS)"; finish; }
  show "curl https://localhost:8089/services/data/indexes/$INDEX   (in $SP_POD; password on stdin)"
  local code; code="$(sp_rest -o /dev/null -w '%{http_code}' "https://localhost:8089/services/data/indexes/$INDEX?output_mode=json")"
  if [ "$code" = 200 ]; then pass "metrics index $INDEX exists"; return; fi
  show "curl -X POST https://localhost:8089/services/data/indexes -d name=$INDEX -d datatype=metric"
  code="$(sp_rest -o /dev/null -w '%{http_code}' -X POST https://localhost:8089/services/data/indexes -d "name=$INDEX" -d datatype=metric)"
  case "$code" in 200|201|409) pass "metrics index $INDEX created";; *) fail "could not create the metrics index $INDEX (HTTP ${code:-none})"; finish;; esac
}

sp_ensure_token() {
  show "ensure_splunk_hec_token $TOKEN_NAME $INDEX   (DEMO's helper; token not shown)"
  SP_TOKEN="$(SPLUNK_NAMESPACE="$SP_NS" bash -c '. "$1" >/dev/null 2>&1; ensure_splunk_hec_token "$2" "$3"' _ "$SP_LIB" "$TOKEN_NAME" "$INDEX" 2>/dev/null | tail -1)"
  [ -n "$SP_TOKEN" ] && pass "HEC token $TOKEN_NAME ready (not shown)" || { fail "could not get the HEC token $TOKEN_NAME"; finish; }
}

sp_secret() {
  show "kubectl apply -f - (Secret $SEC: DB_USER, DB_PASSWORD, SPLUNK_HEC_TOKEN; values not shown)"
  SP_TOKEN="$SP_TOKEN" python3 - "$CDB_SECRET_FILE" "$SEC" "$SP_NS" "$CDB_USER" "$CDB_NAME" <<'PY' | K apply -f - >/dev/null
import base64, json, os, sys
f, name, ns, user, db = sys.argv[1:6]
enc = next((l.split("=", 1)[1].strip() for l in open(f, encoding="utf-8") if l.startswith("CUSTOMER_DB_PASS_B64=")), "")
if not enc:
    sys.exit("password file has no password")
b = lambda s: base64.b64encode(s.encode()).decode()
print(json.dumps({"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
  "metadata": {"name": name, "namespace": ns, "labels": {"runshore.io/customer-db": db}},
  "data": {"DB_USER": b(user), "DB_PASSWORD": enc, "SPLUNK_HEC_TOKEN": b(os.environ["SP_TOKEN"])}}))
PY
  local rc=("${PIPESTATUS[@]}")
  [ "${rc[0]}" = 0 ] && [ "${rc[1]}" = 0 ] && pass "login Secret $SEC in place" || { fail "could not create the Secret $SEC"; finish; }
}

sp_otel_config() {  # sp_otel_config <receiver id> <receiver yaml, indented 2>
  printf 'receivers:\n%s\nprocessors:\n  resource:\n    attributes:\n' "$2"
  printf '      - {key: runshore_owner, value: "%s", action: upsert}\n      - {key: runshore_customer, value: "%s", action: upsert}\n' "$OWNER_TAG" "$LABEL_CUSTOMER"
  printf '      - {key: runshore_database, value: "%s", action: upsert}\n      - {key: runshore_engine, value: "%s", action: upsert}\n  batch: {}\n' "$CDB_NAME" "$ENGINE"
  printf 'exporters:\n  splunk_hec:\n    token: ${env:SPLUNK_HEC_TOKEN}\n    endpoint: "%s"\n    index: "%s"\n    source: "runshore"\n    sourcetype: "runshore:metrics"\n    tls:\n      insecure_skip_verify: true\n' "$SP_HEC" "$INDEX"
  printf 'service:\n  pipelines:\n    metrics:\n      receivers: [%s]\n      processors: [resource, batch]\n      exporters: [splunk_hec]\n' "$1"
}

sp_validate() {  # runshore-splunk-validate-wait: the collector image checks the config before anything starts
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

sp_manifest() {  # sp_manifest <image> <container yaml lines> <configmap data yaml>
  printf 'apiVersion: v1\nkind: ConfigMap\nmetadata: {name: %s, namespace: %s, labels: {runshore.io/customer-db: %s}}\ndata:\n%s\n---\n' "$CM" "$SP_NS" "$CDB_NAME" "$3"
  cat <<EOF_D
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ${DEP}
  namespace: ${SP_NS}
  labels: {app.kubernetes.io/name: ${DEP}, runshore.io/customer-db: ${CDB_NAME}, runshore.io/owner: ${OWNER_TAG}}
spec:
  replicas: 1
  selector: {matchLabels: {app.kubernetes.io/name: ${DEP}}}
  template:
    metadata:
      labels: {app.kubernetes.io/name: ${DEP}, runshore.io/customer-db: ${CDB_NAME}, runshore.io/owner: ${OWNER_TAG}}
      annotations: {runshore.io/config: "$(printf '%s' "$3" | cksum | cut -d' ' -f1)"}
    spec:
      containers:
        - name: collector
          image: $1
$2
          envFrom: [{secretRef: {name: ${SEC}}}]
          volumeMounts: [{name: conf, mountPath: /conf}]
          resources: {requests: {cpu: 50m, memory: 64Mi}, limits: {cpu: 500m, memory: 256Mi}}
      volumes: [{name: conf, configMap: {name: ${CM}}}]
EOF_D
}

sp_apply() {  # sp_apply <manifest>
  show "kubectl apply -f - (ConfigMap $CM + Deployment $DEP)"
  printf '%s\n' "$1" | K apply -f - >/dev/null && pass "collector $DEP applied" || { fail "could not apply the collector $DEP"; finish; }
  show "kubectl rollout status deployment/$DEP -n $SP_NS --timeout=240s"
  kubectl rollout status "deployment/$DEP" -n "$SP_NS" --timeout=240s >/dev/null 2>&1 && pass "collector $DEP is running" \
    || { fail "collector $DEP did not start within 240 s (last log lines below)"; sp_logs; finish; }
}

sp_logs() { K logs -n "$SP_NS" "deployment/$DEP" --tail=8 2>/dev/null | sed -E 's/(password|PASSWORD|token|TOKEN)[=:" ]+[^ ,"]*/\1=***/g; s/^/CHECK FAIL collector log: /'; }

sp_verify() {  # Splunk has this database's metrics
  local spl n="" i
  spl="| mstats count(_value) as n where index=${INDEX} AND metric_name=\"*\" AND runshore_database=\"${CDB_NAME}\" earliest=-15m"
  show "Splunk search: $spl   (up to 3 minutes)"
  for i in $(seq 1 12); do
    n="$(sp_rest https://localhost:8089/services/search/jobs/export --data-urlencode "search=$spl" -d output_mode=csv 2>/dev/null | tail -1 | tr -dc '0-9')"
    [ -n "$n" ] && [ "$n" -gt 0 ] 2>/dev/null && break; n=""; sleep 15
  done
  if [ -n "$n" ]; then pass "Splunk has metrics from $CDB_NAME ($n data points in $INDEX)"
  else fail "no metrics from $CDB_NAME reached Splunk within 3 minutes (collector log below)"; sp_logs; fi
}

sp_unregister() {
  show "kubectl delete deployment $DEP, configmap $CM, secret $SEC -n $SP_NS --ignore-not-found"
  K delete deployment "$DEP" -n "$SP_NS" --ignore-not-found --wait=true >/dev/null 2>&1 \
    && K delete configmap "$CM" -n "$SP_NS" --ignore-not-found >/dev/null 2>&1 \
    && K delete secret "$SEC" -n "$SP_NS" --ignore-not-found >/dev/null 2>&1 \
    && pass "Splunk collector for $CDB_NAME removed" || fail "could not remove the Splunk collector for $CDB_NAME"
  rm -f "$STATE_FILE"
}

sp_monitor() {  # sp_monitor <collector text>
  local ready; ready="$(K get deployment "$DEP" -n "$SP_NS" -o jsonpath='{.status.readyReplicas}' 2>/dev/null)"
  if [ "${ready:-0}" -ge 1 ] 2>/dev/null; then pass "$CDB_NAME has its Splunk collector ($DEP, running)"; printf 'MONITOR_JSON {"tool":"splunk","registered":true,"collector":"%s"}\n' "$1"
  elif K get deployment "$DEP" -n "$SP_NS" >/dev/null 2>&1; then warn "$CDB_NAME's Splunk collector $DEP is not ready"; printf 'MONITOR_JSON {"tool":"splunk","registered":true,"collector":"%s"}\n' "$1"
  else fail "$CDB_NAME is not registered with Splunk"; printf 'MONITOR_JSON {"tool":"splunk","registered":false,"collector":"%s"}\n' "$1"; fi
}

sp_state_write() {
  mkdir -p "$SP_STATE_DIR"
  printf '{\n  "status": "REGISTERED",\n  "database": "%s",\n  "engine": "%s",\n  "address": "%s:%s",\n  "index": "%s",\n  "verified_at": "%s"\n}\n' \
    "$CDB_NAME" "$ENGINE" "$HOST" "$CDB_PORT" "$INDEX" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$STATE_FILE.tmp" && mv "$STATE_FILE.tmp" "$STATE_FILE"
}

sp_begin() {  # monitor / unregister / test; returns only for register
  if [ "$ACTION" = monitor ]; then sp_monitor "$1"; finish; fi
  sp_check_splunk
  if [ "$ACTION" = unregister ]; then sp_unregister; finish; fi
  sp_net_check
  [ "$ACTION" = test ] && finish
  [ "$FAILS" -eq 0 ] || finish
}

sp_run_otel() {  # sp_run_otel <collector text> <receiver id> <receiver yaml>
  sp_begin "$1"
  local cfg; cfg="$(sp_otel_config "$2" "$3")"
  sp_validate "$cfg"
  sp_ensure_index; sp_ensure_token; sp_secret
  sp_apply "$(sp_manifest "$OTEL_IMAGE" '          imagePullPolicy: IfNotPresent
          args: ["--config=/conf/config.yaml"]' "  config.yaml: |
$(printf '%s\n' "$cfg" | sed 's/^/    /')")"
  sp_verify
  [ "$FAILS" -eq 0 ] && sp_state_write
  finish
}
