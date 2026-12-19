#!/usr/bin/env bash
# inhouse/import/lib/imp.sh (runshore-inhouse-import): shared by every engine's import.sh.
# Contract (same as the observability adapters): CHECK PASS|WARN|FAIL <text>, RESULT=OK|FAIL.
# Stages: validate | provision | load | verify | drop | stop | start. Inputs (from the backend): R IMP_ID
# IMP_CUSTOMER IMP_APP IMP_NAME IMP_ENGINE IMP_SOURCE IMP_TARGET IMP_DIR IMP_DUMP, and (v2) IMP_KUBE_CONTEXT
# (the copy's own cluster: every kubectl call uses it), IMP_SCOPE, IMP_MEM_REQUEST, IMP_MEM_LIMIT.
# Dedicated imports own a StatefulSet + Service + PVC. Shared MySQL imports instead use an existing
# Inhouse server and create only a schema plus a per-database Secret. Resources are labelled owner,
# customer, application and database. Passwords stay in Kubernetes Secrets and are never printed.
NS="${INHOUSE_NAMESPACE:-inhouse}"
# The same library is sourced by dedicated imports and by Database-server adapters.
# Server creation has no IMP_SERVER_ID and is never a shared import.
IMP_SERVER_ID="${IMP_SERVER_ID:-}"
SHARED_SERVER="${SHARED_SERVER:-0}"
FAILS=0
pass()   { echo "CHECK PASS $*"; }
warn()   { echo "CHECK WARN $*"; }
fail()   { echo "CHECK FAIL $*"; FAILS=$((FAILS+1)); }
show()   { echo "  + $*"; }
finish() { [ "$FAILS" -eq 0 ] && echo "RESULT=OK" || echo "RESULT=FAIL"; exit 0; }
# K: one request (30 s at most); KW: waits (rollout, wait) that must outlast 30 s. Both use the copy's own cluster.
K()      { if [ -n "${IMP_KUBE_CONTEXT:-}" ]; then kubectl --context "$IMP_KUBE_CONTEXT" --request-timeout=30s "$@"; else kubectl --request-timeout=30s "$@"; fi; }
KW()     { if [ -n "${IMP_KUBE_CONTEXT:-}" ]; then kubectl --context "$IMP_KUBE_CONTEXT" "$@"; else kubectl "$@"; fi; }

imp_inputs() {
  local v
  for v in R IMP_ID IMP_CUSTOMER IMP_APP IMP_NAME IMP_TARGET IMP_DIR IMP_DUMP; do [ -n "${!v:-}" ] || { fail "missing input $v"; finish; }; done
  DBN="$(printf '%s' "$IMP_NAME" | tr '-' '_')"            # the database inside the instance
  CLEAN="$IMP_DIR/dump.clean"
  if [ -n "${IMP_SERVER_ID:-}" ]; then
    [[ "${IMP_SERVER_ID}" =~ ^[a-z0-9][a-z0-9-]{1,62}$ ]] || { fail "invalid shared server ID"; finish; }
    [ -n "${IMP_SERVER_RES:-}" ] && [ -n "${IMP_SERVER_SECRET:-}" ] || { fail "shared server resource or credentials Secret missing"; finish; }
    SHARED_SERVER=1
    RES="$IMP_SERVER_RES"; POD="${RES}-0"; HOST="${RES}.${NS}.svc.cluster.local"
    ROOT_SEC="$IMP_SERVER_SECRET"
    if command -v sha256sum >/dev/null 2>&1; then
      USER_SUFFIX="$(printf '%s' "$IMP_ID" | sha256sum | cut -c1-12)"
    else
      USER_SUFFIX="$(printf '%s' "$IMP_ID" | shasum -a 256 | cut -c1-12)"
    fi
    APP_USER="rsapp_${USER_SUFFIX}"; MONITOR_USER="rsmon_${USER_SUFFIX}"
    SEC="inhdb-${USER_SUFFIX}"
    LABELS="runshore.io/owner: inhouse, runshore.io/kind: database, runshore.io/server: ${IMP_SERVER_ID}, runshore.io/customer: ${IMP_CUSTOMER}, runshore.io/application: ${IMP_APP}, runshore.io/database: ${IMP_NAME}"
  else
    SHARED_SERVER=0; ROOT_SEC="$RES-creds"
    RES="$(printf 'inh-%s-%s' "$IMP_CUSTOMER" "$IMP_NAME" | cut -c1-52 | sed 's/-*$//')"
    SEC="${RES}-creds"; POD="${RES}-0"; HOST="${RES}.${NS}.svc.cluster.local"
    APP_USER="runshore_app"; MONITOR_USER="runshore_monitor"
    LABELS="runshore.io/owner: inhouse, runshore.io/customer: ${IMP_CUSTOMER}, runshore.io/application: ${IMP_APP}, runshore.io/database: ${IMP_NAME}"
  fi
}

imp_cluster() {
  show "kubectl --context ${IMP_KUBE_CONTEXT:-<current>} get --raw /readyz"
  K get --raw=/readyz >/dev/null 2>&1 || { fail "Kubernetes (${IMP_KUBE_CONTEXT:-current context}) is not answering."; finish; }
  pass "cluster ${IMP_KUBE_CONTEXT:-current context} (scope ${IMP_SCOPE:-kubernetes})"
  show "kubectl apply namespace $NS (label runshore.io/owner=inhouse)"
  printf 'apiVersion: v1\nkind: Namespace\nmetadata: {name: %s, labels: {runshore.io/owner: inhouse}}\n' "$NS" | K apply -f - >/dev/null \
    && pass "namespace $NS ready" || { fail "could not create namespace $NS"; finish; }
}

# imp_secret: ROOT_PASSWORD, APP_PASSWORD, MONITOR_PASSWORD (random; created once, kept on re-runs).
imp_secret() {
  if K get secret "$SEC" -n "$NS" >/dev/null 2>&1; then pass "database credentials Secret $SEC exists (kept)"; return; fi
  show "kubectl apply -f - (Secret $SEC: per-database application and monitoring passwords, not shown)"
  python3 - "$SEC" "$NS" "$IMP_NAME" "${IMP_SERVER_ID:-}" <<'PY' | K apply -f - >/dev/null && pass "database credentials Secret $SEC created" || { fail "could not create $SEC"; finish; }
import base64, json, secrets, string, sys
name, ns, db, server = sys.argv[1:5]
pw = lambda: "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(32))
b = lambda s: base64.b64encode(s.encode()).decode()
labels = {"runshore.io/owner": "inhouse", "runshore.io/database": db}
if server:
    labels["runshore.io/server"] = server
data = {"APP_PASSWORD": b(pw()), "MONITOR_PASSWORD": b(pw())}
if not server:  # dedicated imports own their server and therefore need its root password
    data["ROOT_PASSWORD"] = b(pw())
print(json.dumps({"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
  "metadata": {"name": name, "namespace": ns, "labels": labels}, "data": data}))
PY
}

imp_get() {
  local secret="$SEC"
  if [ "$1" = ROOT_PASSWORD ] && [ "${SHARED_SERVER:-0}" = 1 ]; then secret="$ROOT_SEC"; fi
  K get secret "$secret" -n "$NS" -o "jsonpath={.data.$1}" 2>/dev/null | base64 -d 2>/dev/null
}

# imp_apply <manifest>: StatefulSet + Service; then wait until the pod is ready.
imp_apply() {
  show "kubectl apply -f - (StatefulSet + Service $RES in $NS; memory ${IMP_MEM_REQUEST:-256Mi} requested, ${IMP_MEM_LIMIT:-2Gi} at most)"
  printf '%s\n' "$1" | K apply -f - >/dev/null && pass "instance $RES applied" || { fail "could not apply $RES"; finish; }
  imp_wait_ready
}

# imp_wait_ready: rollout status, and on failure say what really happened (v2), with the pod's state,
# its recent events and its last log lines.
imp_wait_ready() {
  show "kubectl rollout status statefulset/$RES -n $NS --timeout=600s"
  local t0=$SECONDS secs
  if KW rollout status "statefulset/$RES" -n "$NS" --timeout=600s >/dev/null 2>&1; then pass "instance $RES is running"; return; fi
  secs=$((SECONDS - t0))
  if ! K get statefulset "$RES" -n "$NS" >/dev/null 2>&1; then fail "instance $RES was removed while it was starting (after ${secs}s): something else deleted it"
  elif [ "$secs" -ge 590 ]; then fail "instance $RES did not become ready within 10 minutes (details below)"
  else fail "instance $RES stopped starting after ${secs}s (details below)"; fi
  echo "    pod: $(K get pod "$POD" -n "$NS" -o jsonpath='{.status.phase} {.status.containerStatuses[*].state.waiting.reason} {.status.containerStatuses[*].lastState.terminated.reason}' 2>/dev/null)"
  K get events -n "$NS" --field-selector "involvedObject.name=$POD" --sort-by=.lastTimestamp 2>/dev/null | tail -5 | sed 's/^/    /'
  K logs -n "$NS" "$POD" --tail=8 2>/dev/null | sed 's/^/    /'
  finish
}

# imp_sts <image> <port> <data mount> <env yaml> [<extra container yaml>]
imp_sts() {
  cat <<EOF
apiVersion: v1
kind: Service
metadata: {name: ${RES}, namespace: ${NS}, labels: {${LABELS}}}
spec:
  selector: {app.kubernetes.io/name: ${RES}}
  ports: [{name: db, port: ${2}, targetPort: ${2}}]
---
apiVersion: apps/v1
kind: StatefulSet
metadata: {name: ${RES}, namespace: ${NS}, labels: {${LABELS}}}
spec:
  serviceName: ${RES}
  replicas: 1
  selector: {matchLabels: {app.kubernetes.io/name: ${RES}}}
  template:
    metadata: {labels: {app.kubernetes.io/name: ${RES}, ${LABELS}}}
    spec:
      containers:
        - name: db
          image: ${1}
          imagePullPolicy: IfNotPresent
          ports: [{containerPort: ${2}}]
${4}
          volumeMounts: [{name: data, mountPath: ${3}}]
          resources: {requests: {cpu: 100m, memory: ${IMP_MEM_REQUEST:-256Mi}}, limits: {memory: ${IMP_MEM_LIMIT:-2Gi}}}
${5:-}
  volumeClaimTemplates:
    - metadata: {name: data, labels: {${LABELS}}}
      spec: {accessModes: [ReadWriteOnce], resources: {requests: {storage: ${STORAGE:-5Gi}}}}
EOF
}

# imp_copy: the cleaned dump into the pod (/tmp/import.dump).
imp_copy() {
  show "kubectl cp $(basename "$1") $NS/$POD:/tmp/import.dump"
  K cp "$1" "$NS/$POD:/tmp/import.dump" -c db >/dev/null 2>&1 && pass "dump copied into $POD" || { fail "could not copy the dump into $POD"; finish; }
}

# imp_exec <command run in the pod; the stdin of this function goes to it>
imp_exec() { K exec -i -n "$NS" "$POD" -c db -- bash -c "$1"; }

# imp_record <port> <user> <database>: the line the backend turns into the INHOUSE database record.
imp_record() {
  imp_get MONITOR_PASSWORD > "$IMP_DIR/monitor.pass"; chmod 600 "$IMP_DIR/monitor.pass"
  echo "RECORD host=$HOST port=$1 user=$2 database=$3"
  pass "the copy will appear as Inhouse database $IMP_NAME ($HOST:$1, account $2)"
}

# imp_scale 0|1: stop (data and storage kept) or start a finished import's copy (v2).
imp_scale() {
  K get statefulset "$RES" -n "$NS" >/dev/null 2>&1 || { fail "instance $RES not found on ${IMP_KUBE_CONTEXT:-the current context}"; finish; }
  show "kubectl scale statefulset/$RES -n $NS --replicas=$1"
  K scale statefulset "$RES" -n "$NS" --replicas="$1" >/dev/null 2>&1 || { fail "could not scale $RES"; finish; }
  if [ "$1" = 0 ]; then
    show "kubectl wait --for=delete pod/$POD -n $NS --timeout=180s"
    KW wait --for=delete "pod/$POD" -n "$NS" --timeout=180s >/dev/null 2>&1 || true
    if K get pod "$POD" -n "$NS" >/dev/null 2>&1; then warn "instance $RES is still stopping"; else pass "instance $RES stopped (storage and data kept)"; fi
  else
    imp_wait_ready
  fi
}

# imp_lifecycle: the stages every engine shares (drop, stop, start).
imp_lifecycle() {
  case "$STAGE" in
    drop)  imp_drop; finish;;
    stop|start)
      if [ "$SHARED_SERVER" = 1 ]; then fail "this database belongs to shared server $IMP_SERVER_ID; manage server Start/Stop under Database servers"; finish; fi
      if [ "$STAGE" = stop ]; then imp_scale 0; else imp_scale 1; fi
      finish;;
  esac
}

imp_drop() {
  if [ "$SHARED_SERVER" = 1 ]; then
    if [ -f "$IMP_DIR/shared-db-created" ]; then
      show "drop only database $DBN and its dedicated app/monitor accounts on shared server $IMP_SERVER_ID"
      printf "DROP DATABASE IF EXISTS \`%s\`;\nDROP USER IF EXISTS '%s'@'%%';\nDROP USER IF EXISTS '%s'@'%%';\n" "$DBN" "$APP_USER" "$MONITOR_USER" \
        | imp_exec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot' >/dev/null 2>&1 \
        || { fail "could not remove database $DBN from shared server $IMP_SERVER_ID"; return; }
      rm -f "$IMP_DIR/shared-db-created"
    else
      pass "this import did not create a database on shared server $IMP_SERVER_ID; existing server databases are untouched"
    fi
    K delete secret "$SEC" -n "$NS" --ignore-not-found >/dev/null 2>&1 \
      && pass "per-database credentials removed; shared server, service and PVC preserved" \
      || fail "could not remove per-database credentials $SEC"
    return
  fi
  show "kubectl delete statefulset,service,secret,pvc -n $NS -l runshore.io/database=$IMP_NAME,runshore.io/owner=inhouse"
  K delete statefulset,service -n "$NS" -l "runshore.io/database=$IMP_NAME,runshore.io/owner=inhouse" --ignore-not-found --wait=true >/dev/null 2>&1 \
    && K delete secret "$SEC" -n "$NS" --ignore-not-found >/dev/null 2>&1 \
    && K delete pvc -n "$NS" -l "runshore.io/database=$IMP_NAME,runshore.io/owner=inhouse" --ignore-not-found >/dev/null 2>&1 \
    && pass "instance $RES, its storage and Secret removed" || fail "could not remove $RES"
}

# imp_sanitize <engine>: privileged statements out, reported; refuses a dump holding several databases.
imp_sanitize() {
  show "python3 inhouse/import/lib/sanitize.py $1 dump -> dump.clean"
  local out rc; out="$(python3 "$R/inhouse/import/lib/sanitize.py" "$1" "$IMP_DUMP" "$CLEAN" 2>&1)"; rc=$?
  if [ "$rc" = 2 ]; then return 2; fi
  [ "$rc" = 0 ] || { fail "the dump could not be read ($(printf '%s' "$out" | tail -1))"; finish; }
  local n; n="$(printf '%s\n' "$out" | sed -n 's/^DATABASES //p')"
  [ "${n:-0}" -le 1 ] || { fail "the dump holds $n databases: export each database to its own dump and import them separately"; finish; }
  if printf '%s\n' "$out" | grep -q '^REMOVED'; then
    printf '%s\n' "$out" | sed -n 's/^REMOVED \([0-9]*\) \(.*\)$/\2: \1/p' | while IFS= read -r l; do warn "removed from the dump (never run): $l"; done
  else pass "no privileged statements in the dump"; fi
  pass "dump checked: $(wc -c < "$CLEAN" | tr -d ' ') bytes to load"
}
