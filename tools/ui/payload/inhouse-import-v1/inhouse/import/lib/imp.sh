#!/usr/bin/env bash
# inhouse/import/lib/imp.sh (runshore-inhouse-import): shared by every engine's import.sh.
# Contract (same as the observability adapters): CHECK PASS|WARN|FAIL <text>, RESULT=OK|FAIL.
# Stages: validate | provision | load | verify | drop. Inputs (from the backend): R IMP_ID IMP_CUSTOMER
# IMP_APP IMP_NAME IMP_ENGINE IMP_SOURCE IMP_TARGET IMP_DIR IMP_DUMP.
# Every import gets its own instance in namespace inhouse (StatefulSet + Service + PVC + Secret, all
# named inh-<customer>-<name> and labelled with owner, customer, application and database).
# Passwords are random, kept in the instance's Secret, never on a command line here and never printed.
NS="${INHOUSE_NAMESPACE:-inhouse}"
FAILS=0
pass()   { echo "CHECK PASS $*"; }
warn()   { echo "CHECK WARN $*"; }
fail()   { echo "CHECK FAIL $*"; FAILS=$((FAILS+1)); }
show()   { echo "  + $*"; }
finish() { [ "$FAILS" -eq 0 ] && echo "RESULT=OK" || echo "RESULT=FAIL"; exit 0; }
K()      { kubectl --request-timeout=30s "$@"; }

imp_inputs() {
  local v
  for v in R IMP_ID IMP_CUSTOMER IMP_APP IMP_NAME IMP_TARGET IMP_DIR IMP_DUMP; do [ -n "${!v:-}" ] || { fail "missing input $v"; finish; }; done
  RES="$(printf 'inh-%s-%s' "$IMP_CUSTOMER" "$IMP_NAME" | cut -c1-52 | sed 's/-*$//')"
  DBN="$(printf '%s' "$IMP_NAME" | tr '-' '_')"            # the database inside the instance
  SEC="${RES}-creds"; POD="${RES}-0"; HOST="${RES}.${NS}.svc.cluster.local"
  LABELS="runshore.io/owner: inhouse, runshore.io/customer: ${IMP_CUSTOMER}, runshore.io/application: ${IMP_APP}, runshore.io/database: ${IMP_NAME}"
  CLEAN="$IMP_DIR/dump.clean"
}

imp_cluster() {
  show "kubectl get --raw /readyz"
  K get --raw=/readyz >/dev/null 2>&1 || { fail "Kubernetes is not answering."; finish; }
  show "kubectl apply namespace $NS (label runshore.io/owner=inhouse)"
  printf 'apiVersion: v1\nkind: Namespace\nmetadata: {name: %s, labels: {runshore.io/owner: inhouse}}\n' "$NS" | K apply -f - >/dev/null \
    && pass "namespace $NS ready" || { fail "could not create namespace $NS"; finish; }
}

# imp_secret: ROOT_PASSWORD, APP_PASSWORD, MONITOR_PASSWORD (random; created once, kept on re-runs).
imp_secret() {
  if K get secret "$SEC" -n "$NS" >/dev/null 2>&1; then pass "credentials Secret $SEC exists (kept)"; return; fi
  show "kubectl apply -f - (Secret $SEC: three random passwords, not shown)"
  python3 - "$SEC" "$NS" "$IMP_NAME" <<'PY' | K apply -f - >/dev/null && pass "credentials Secret $SEC created" || { fail "could not create $SEC"; finish; }
import base64, json, secrets, string, sys
name, ns, db = sys.argv[1:4]
pw = lambda: "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(24))
b = lambda s: base64.b64encode(s.encode()).decode()
print(json.dumps({"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
  "metadata": {"name": name, "namespace": ns, "labels": {"runshore.io/owner": "inhouse", "runshore.io/database": db}},
  "data": {"ROOT_PASSWORD": b(pw()), "APP_PASSWORD": b(pw()), "MONITOR_PASSWORD": b(pw())}}))
PY
}

imp_get() { K get secret "$SEC" -n "$NS" -o "jsonpath={.data.$1}" 2>/dev/null | base64 -d 2>/dev/null; }

# imp_apply <manifest>: StatefulSet + Service; then wait until the pod is ready.
imp_apply() {
  show "kubectl apply -f - (StatefulSet + Service $RES in $NS)"
  printf '%s\n' "$1" | K apply -f - >/dev/null && pass "instance $RES applied" || { fail "could not apply $RES"; finish; }
  show "kubectl rollout status statefulset/$RES -n $NS --timeout=600s"
  if kubectl rollout status "statefulset/$RES" -n "$NS" --timeout=600s >/dev/null 2>&1; then pass "instance $RES is running"
  else fail "instance $RES did not become ready within 10 minutes (last log lines below)"; K logs -n "$NS" "$POD" --tail=8 2>/dev/null | sed 's/^/    /'; finish; fi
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
          resources: {requests: {cpu: 100m, memory: 256Mi}, limits: {memory: 2Gi}}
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

imp_drop() {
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
