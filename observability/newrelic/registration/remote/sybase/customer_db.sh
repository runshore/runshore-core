#!/usr/bin/env bash
# observability/newrelic/registration/remote/sybase/customer_db.sh   (runshore-cdb-tools)
# Registers a CUSTOMER SAP ASE database with New Relic, as DEMO does (kubernetes/sybase/register.sh):
# the nri-db JDBC collector (image nri-db-sybase:local, DEMO's query set input_sybase.json: 14 MDA tables
# in master) as its own Deployment <owner>-<name>-nridb, logging in as the customer's monitoring account
# (mon_role). The password is encrypted with nri-db's own tool inside the cluster (a one-off pod, password
# on stdin), then stored in a Kubernetes Secret: never on a command line, never printed.
# Usage: customer_db.sh test|register|unregister|monitor   (inputs and output: lib/nr_customer.sh)
set -u
ACTION="${1:-}"
case "$ACTION" in test|register|unregister|monitor) ;; *) echo "usage: $0 test|register|unregister|monitor"; echo "RESULT=FAIL"; exit 2;; esac
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
. "$R/observability/newrelic/registration/remote/lib/nr_customer.sh"
nr_inputs
DEP="${RES}-nridb"; ENV_SEC="${RES}-nridb-env"; CFG_SEC="${RES}-nridb-config"
IMG="${NRI_DB_IMAGE:-nri-db-sybase:local}"

remove_all() {
  show "kubectl delete deployment $DEP, secrets $ENV_SEC $CFG_SEC -n $NR_NS --ignore-not-found"
  K delete deployment "$DEP" -n "$NR_NS" --ignore-not-found --wait=true >/dev/null 2>&1 \
    && K delete secret "$ENV_SEC" "$CFG_SEC" -n "$NR_NS" --ignore-not-found >/dev/null 2>&1
}

if [ "$ACTION" = monitor ]; then
  if K get deployment "$DEP" -n "$NR_NS" >/dev/null 2>&1; then
    pass "$CDB_NAME has its nri-db collector in New Relic ($DEP)"; nr_monitor_json true "nri-db"
  else fail "$CDB_NAME is not registered with New Relic"; nr_monitor_json false "nri-db"; fi
  finish
fi
nr_check_newrelic
if [ "$ACTION" = unregister ]; then
  remove_all && pass "nri-db collector for $CDB_NAME removed" || fail "could not remove the nri-db collector for $CDB_NAME"
  nr_state_remove; finish
fi
nr_net_check
show "minikube image ls | grep $IMG   (the collector image DEMO's Sybase registration builds)"
if command -v minikube >/dev/null 2>&1 && minikube image ls 2>/dev/null | grep -Fq "$IMG"; then pass "collector image $IMG is in the cluster"
else fail "collector image $IMG is not in the cluster. Register DEMO's Sybase with New Relic once (it builds the image), then try again."; fi
[ "$ACTION" = test ] && finish
[ "$FAILS" -eq 0 ] || finish

# New Relic account values: the same lookup as DEMO's registration (ADMIN / setup first; never printed)
ROOT_DIR="$R"
source "$R/observability/newrelic/lib/licence.sh"
dbplat_newrelic_licence >/dev/null 2>&1 || { fail "New Relic licence key is not set. Enter it in ADMIN or in setup."; finish; }
for _v in NEW_RELIC_ACCOUNT_ID NEW_RELIC_INSERT_KEY; do
  _dbplat_nr_usable "${!_v:-}" && continue
  for _f in "$R/shared/secrets/runtime/secrets.env" "$R/shared/env/newrelic.local.env" "$R/shared/env/newrelic.env"; do
    if _x="$(_dbplat_nr_from_file "$_f" "$_v")"; then printf -v "$_v" '%s' "$_x"; export "$_v"; break; fi
  done
done
unset _v _f _x
_dbplat_nr_usable "${NEW_RELIC_ACCOUNT_ID:-}" || { fail "New Relic account ID is not set. Enter it in ADMIN or in setup."; finish; }
_dbplat_nr_usable "${NEW_RELIC_INSERT_KEY:-}" || { fail "New Relic insert key is not set. Enter it in ADMIN or in setup."; finish; }
export NRIA_LICENSE_KEY NEW_RELIC_ACCOUNT_ID NEW_RELIC_INSERT_KEY
pass "New Relic account ID, insert key and licence key found (not shown)"

# the encryption password nri-db uses (one for every customer collector, kept with DEMO's state, mode 600)
EPF="$NR_STATE_DIR/customer-nridb-encryption-password"
mkdir -p "$NR_STATE_DIR"
if [ ! -s "$EPF" ]; then ( umask 077; { openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 30; printf '\n'; } > "$EPF.tmp" && mv "$EPF.tmp" "$EPF" ); fi
EKEY="$(head -n1 "$EPF" | tr -d '\r\n')"   # one line, whatever the file ends with
[ -s "$EPF" ] || { fail "could not create the nri-db encryption password file"; finish; }

# 1. encrypt the monitoring password with nri-db's own tool, inside the cluster (stdin: key, then password)
show "kubectl run ${RES}-encrypt -n $NR_NS --rm -i --image=$IMG --image-pull-policy=Never -- encrypt-password   (key and password on stdin, not shown)"
ENC="$( { printf '%s\n' "$EKEY"; python3 - "$CDB_SECRET_FILE" <<'PY'
import base64, sys
enc = next((l.split("=", 1)[1].strip() for l in open(sys.argv[1], encoding="utf-8") if l.startswith("CUSTOMER_DB_PASS_B64=")), "")
sys.stdout.write(base64.b64decode(enc).decode("utf-8") + "\n" if enc else "\n")
PY
} | kubectl run "${RES}-encrypt-$$" -n "$NR_NS" --rm -i --quiet --restart=Never --image="$IMG" --image-pull-policy=Never \
      --command -- sh -c 'read -r E; read -r P; NRIDB_ENCRYPTION_PASSWORD="$E" /app/nri-db/bin/encrypt-password "$P"' 2>/dev/null \
  | grep -E '^ENC\(.*\)$' | tail -1 )"
[ -n "$ENC" ] && pass "monitoring password encrypted with nri-db's tool (not shown)" || { fail "could not encrypt the monitoring password (nri-db encrypt-password in a one-off pod)"; finish; }

# 2. Secrets: licence + encryption key (env), plugin.json (agent: the customer's host, port, monitoring account)
show "kubectl apply Secret $ENV_SEC (NRIA_LICENSE_KEY, NRIDB_ENCRYPTION_PASSWORD; from stdin, not shown)"
{ printf 'NRIA_LICENSE_KEY=%s\n' "$NRIA_LICENSE_KEY"; printf 'NRIDB_ENCRYPTION_PASSWORD=%s\n' "$EKEY"; } \
  | K create secret generic "$ENV_SEC" -n "$NR_NS" --from-env-file=/dev/stdin --dry-run=client -o yaml | K apply -f - >/dev/null \
  && pass "Secret $ENV_SEC in place" || { fail "could not create Secret $ENV_SEC"; finish; }
show "kubectl apply Secret $CFG_SEC (plugin.json: agent nri-db/$RES -> $HOST:$CDB_PORT as $CDB_USER, encrypted password)"
NRIDB_ENC="$ENC" python3 - "$HOST" "$CDB_PORT" "$CDB_USER" "$RES" <<'PY' | K create secret generic "$CFG_SEC" -n "$NR_NS" --from-file=plugin.json=/dev/stdin --dry-run=client -o yaml | K apply -f - >/dev/null
import json, os, sys
host, port, user, res = sys.argv[1:5]
password = os.environ["NRIDB_ENC"]   # the ENC(...) value nri-db made, not the plain password
# DEMO's schema, confirmed live there: account_id a string, port an integer
print(json.dumps({
  "global": {"account_id": os.environ["NEW_RELIC_ACCOUNT_ID"],
             "insights_mode": {"insights_insert_key": os.environ["NEW_RELIC_INSERT_KEY"], "insights_data_center": "EU"},
             "data_center": "EU"},
  "agents": [{"name": "nri-db/" + res, "host": host, "port": int(port), "username": user, "password": password,
              "inputfile": "/app/nri-db/config/input_sybase.json", "useSsl": False}]}, indent=2))
PY
[ "${PIPESTATUS[1]}" = 0 ] && pass "Secret $CFG_SEC in place" || { fail "could not create Secret $CFG_SEC"; finish; }
unset ENC EKEY

# 3. the collector (DEMO's Deployment spec)
show "kubectl apply Deployment $DEP (image $IMG, plugin.json from $CFG_SEC)"
cat <<EOF_M | K apply -f - >/dev/null
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ${DEP}
  namespace: ${NR_NS}
  labels: {app.kubernetes.io/name: newrelic-nri-db, app.kubernetes.io/instance: ${RES}, runshore.io/customer-db: ${CDB_NAME}}
spec:
  replicas: 1
  strategy: {type: Recreate}
  selector: {matchLabels: {app.kubernetes.io/name: newrelic-nri-db, app.kubernetes.io/instance: ${RES}}}
  template:
    metadata:
      labels: {app.kubernetes.io/name: newrelic-nri-db, app.kubernetes.io/instance: ${RES}, runshore.io/customer-db: ${CDB_NAME}}
    spec:
      containers:
        - name: nri-db
          image: ${IMG}
          imagePullPolicy: Never
          command: [/app/nri-db/bin/nri-db]
          envFrom: [{secretRef: {name: ${ENV_SEC}}}]
          volumeMounts: [{name: plugin-config, mountPath: /app/nri-db/config/plugin.json, subPath: plugin.json, readOnly: true}]
      volumes: [{name: plugin-config, secret: {secretName: ${CFG_SEC}}}]
EOF_M
[ "${PIPESTATUS[1]}" = 0 ] || { fail "could not apply Deployment $DEP"; finish; }
# runshore-nr-sybase-check-lines: collector lines go out as CHECK FAIL lines, secrets masked
nr_redact() { sed -E 's/(password|passwd|PASSWORD|[Kk]ey|KEY)([=:" ]+)[^ ,"]*/\1\2***/g; s/NR(II|AK)-[A-Za-z0-9_-]+/NR\1-***/g; s/[A-Fa-f0-9]{32,}/***/g'; }
show "kubectl rollout restart + status deployment/$DEP --timeout=180s"
K rollout restart "deployment/$DEP" -n "$NR_NS" >/dev/null 2>&1 || true
kubectl rollout status "deployment/$DEP" -n "$NR_NS" --timeout=180s >/dev/null 2>&1 && pass "nri-db collector $DEP is running" || { fail "nri-db collector $DEP did not start within 180 s"; K logs -n "$NR_NS" "deployment/$DEP" --tail=10 2>/dev/null | nr_redact | sed 's/^/CHECK FAIL nri-db: /'; finish; }

# 4. it logs in and reads the MDA tables (first queries run within a minute)
show "sleep 60; kubectl logs deployment/$DEP --since=2m | grep -iE 'exception|error|login failed'"
sleep 60
BAD="$(K logs -n "$NR_NS" "deployment/$DEP" --since=2m 2>/dev/null | grep -iE 'exception|login failed|error' | grep -viE 'error_?count|errors?=0' | tail -4)"
if [ -n "$BAD" ]; then
  fail "nri-db reports errors reading $HOST:$CDB_PORT (last lines below)"
  printf '%s\n' "$BAD" | nr_redact | sed 's/^/CHECK FAIL nri-db: /'
else
  pass "nri-db reads $HOST:$CDB_PORT with no errors (events arrive in New Relic within a few minutes)"
fi
[ "$FAILS" -eq 0 ] && nr_state_write sybase
finish
