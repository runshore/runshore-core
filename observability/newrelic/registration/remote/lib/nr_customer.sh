#!/usr/bin/env bash
###############################################################################
# observability/newrelic/registration/remote/lib/nr_customer.sh   (runshore-cdb-tools)
# Shared by every engine's New Relic customer_db.sh. Same contract as the PMM adapters
# (observability/pmm/registration/remote/<engine>/customer_db.sh):
#   CHECK PASS|WARN|FAIL <text>   ADDRESS <host:port>   RESULT=OK|FAIL   MONITOR_JSON {...}
# Built from DEMO's New Relic registration (observability/newrelic/registration/kubernetes/<engine>):
# the same namespace, ConfigMap, agents and collectors, pointed at the customer's host instead of a
# cluster service. Read-only towards the customer database: only its monitoring account is used.
# Passwords: read from the stored file by python and written straight into Kubernetes (stdin);
# never on a command line, never printed.
#
# Caller sets R (repo root) and ACTION, then sources this file.
###############################################################################
NR_NS="${NEWRELIC_NAMESPACE:-newrelic}"
NR_CM="${NEWRELIC_CONFIGMAP:-newrelic-bundle-nrk8s-integrations-cfg}"
NR_DS="${NEWRELIC_DAEMONSET:-newrelic-bundle-nrk8s-kubelet}"
NR_LICENSE_SECRET="${NEWRELIC_LICENSE_SECRET:-newrelic-license}"
NR_STATE_DIR="$R/runtime/state/newrelic-registration"
FAILS=0
pass()   { echo "CHECK PASS $*"; }
warn()   { echo "CHECK WARN $*"; }
fail()   { echo "CHECK FAIL $*"; FAILS=$((FAILS+1)); }
show()   { echo "  + $*"; }
finish() { [ "$FAILS" -eq 0 ] && echo "RESULT=OK" || echo "RESULT=FAIL"; exit 0; }
K()      { kubectl --request-timeout=20s "$@"; }

# nr_inputs: the backend's inputs, the address, and the resource names for this database.
nr_inputs() {
  local v
  for v in CDB_NAME CDB_CUSTOMER CDB_PORT CDB_USER CDB_SECRET_FILE; do
    [ -n "${!v:-}" ] || { fail "missing input $v"; finish; }
  done
  [[ "$CDB_NAME" =~ ^[a-z0-9][a-z0-9-]{1,40}$ ]] || { fail "invalid name"; finish; }
  [[ "$CDB_PORT" =~ ^[0-9]{1,5}$ ]] || { fail "invalid port"; finish; }
  HOST="${CDB_HOST:-}"
  [ -n "$HOST" ] || { fail "New Relic needs the database's address. Use Edit to set the host."; finish; }
  [[ "$HOST" =~ ^[A-Za-z0-9.:-]+$ ]] || { fail "invalid host"; finish; }
  [ -r "$CDB_SECRET_FILE" ] || { fail "the stored password file is missing or unreadable. Use Edit to enter the password again."; finish; }
  # Guardrail G4 (docs: Inhouse registration proposal): every name and label carries the owner, so a
  # Customer, an Inhouse and a Demo database can never overwrite each other's New Relic entries.
  case "${CDB_OWNER:-customer}" in runshore) OWNER_TAG=demo;; inhouse) OWNER_TAG=inhouse;; *) OWNER_TAG=customer;; esac
  KEY="${OWNER_TAG}-${CDB_NAME}-config.yml"   # ConfigMap entry (nri-mysql, nri-postgresql)
  RES="${OWNER_TAG}-${CDB_NAME}"              # name prefix for this database's own resources
  [ $(( ${#RES} + 17 )) -le 63 ] || { fail "the name $CDB_NAME is too long for Kubernetes resource names (keep it under $(( 63 - 17 - ${#OWNER_TAG} - 1 )) characters)"; finish; }
  LABEL_CUSTOMER="$(printf '%s' "$CDB_CUSTOMER" | tr -c 'A-Za-z0-9_-' '_' | cut -c1-60)"
  STATE_FILE="$NR_STATE_DIR/${RES}.json"
  echo "ADDRESS $HOST:$CDB_PORT"
}

# nr_check_newrelic: New Relic is deployed here (the same pieces DEMO registration needs).
nr_check_newrelic() {
  show "kubectl get --raw /readyz"
  K get --raw=/readyz >/dev/null 2>&1 || { fail "Kubernetes is not answering."; finish; }
  show "kubectl get namespace $NR_NS"
  K get namespace "$NR_NS" >/dev/null 2>&1 || { fail "New Relic is not deployed here. Deploy it in DEMO (Observability > New Relic) first."; finish; }
  show "kubectl get configmap $NR_CM -n $NR_NS"
  K get configmap "$NR_CM" -n "$NR_NS" >/dev/null 2>&1 || { fail "New Relic's integrations ConfigMap $NR_CM is missing. Redeploy New Relic."; finish; }
  local want ready
  show "kubectl get daemonset $NR_DS -n $NR_NS   (desired / ready)"
  want="$(K get daemonset "$NR_DS" -n "$NR_NS" -o jsonpath='{.status.desiredNumberScheduled}' 2>/dev/null)"
  ready="$(K get daemonset "$NR_DS" -n "$NR_NS" -o jsonpath='{.status.numberReady}' 2>/dev/null)"
  if [ -n "$want" ] && [ "$want" = "$ready" ] && [ "$want" -gt 0 ] 2>/dev/null; then pass "New Relic agents ready ($ready/$want)"; else fail "New Relic agents not ready (${ready:-0}/${want:-?})."; fi
  show "kubectl get secret $NR_LICENSE_SECRET -n $NR_NS   (present? value not read)"
  K get secret "$NR_LICENSE_SECRET" -n "$NR_NS" >/dev/null 2>&1 && pass "New Relic licence Secret present" || fail "New Relic licence Secret $NR_LICENSE_SECRET is missing. Redeploy New Relic."
}

# nr_net_check: New Relic's own pods reach the database's port (TCP only, no login).
nr_net_check() {
  # runshore-nr-netcheck-v1: probe from the pod that runs the database integrations (the kubelet DaemonSet,
  # NR_DS), not the first New Relic pod by name (the control-plane pod: host network, restarts every few
  # minutes on K3s, so its exec sometimes failed and read as "cannot reach"). Each container is tried, with
  # one retry; only a real "closed" is a FAIL. A check that could not run at all is a WARN.
  local pod ctr r="" try
  pod="$(K get pods -n "$NR_NS" --field-selector=status.phase=Running -o name 2>/dev/null | sed -n "s|^pod/\(${NR_DS}-[a-z0-9]*\)$|\1|p" | head -1)"
  [ -n "$pod" ] || pod="$(K get pods -n "$NR_NS" -l app.kubernetes.io/name=newrelic-infrastructure --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
  [ -n "$pod" ] || { fail "no running New Relic pod to test the network from"; return; }
  for ctr in $(K get pod "$pod" -n "$NR_NS" -o jsonpath='{.spec.containers[*].name}' 2>/dev/null); do
    for try in 1 2; do
      show "kubectl exec -n $NR_NS $pod -c $ctr -- (bash /dev/tcp or nc) $HOST:$CDB_PORT"
      r="$(K exec -n "$NR_NS" "$pod" -c "$ctr" -- sh -c "if command -v bash >/dev/null 2>&1; then timeout 6 bash -c '</dev/tcp/$HOST/$CDB_PORT' && echo open || echo closed; elif command -v nc >/dev/null 2>&1; then nc -z -w 6 $HOST $CDB_PORT && echo open || echo closed; else echo untested; fi" 2>/dev/null | tail -1)"
      case "$r" in open|closed|untested) break ;; esac
      [ "$try" = 1 ] && sleep 3
    done
    case "$r" in open|closed) break ;; esac
  done
  case "$r" in
    open)     pass "Network: New Relic's pods reach $HOST:$CDB_PORT (from $pod)" ;;
    closed)   fail "Network: New Relic's pods cannot reach $HOST:$CDB_PORT (firewall, port forward or the database is down)" ;;
    untested) warn "Network: no bash or nc in $pod to test $HOST:$CDB_PORT; the collector will show it" ;;
    *)        warn "Network: the check could not run inside $pod (kubectl exec gave no answer, twice); the collector will show whether it connects" ;;
  esac
}

# nr_set_integration <integration yaml with @@PASSWORD@@>: installs this database's ConfigMap entry.
# python reads the stored password itself and writes the patch to kubectl on stdin.
nr_set_integration() {
  show "kubectl patch configmap $NR_CM -n $NR_NS --patch-file=/dev/stdin   (adds $KEY; password from its file, not shown)"
  NR_TEMPLATE="$1" python3 - "$CDB_SECRET_FILE" "$KEY" <<'PY' | K patch configmap "$NR_CM" -n "$NR_NS" --type=merge --patch-file=/dev/stdin >/dev/null
import base64, json, os, re, sys
secret_file, key = sys.argv[1:3]
enc = ""
for line in open(secret_file, encoding="utf-8"):
    if line.startswith("CUSTOMER_DB_PASS_B64="):
        enc = line.split("=", 1)[1].strip()
        break
pw = base64.b64decode(enc).decode("utf-8") if enc else ""
if not pw:
    sys.exit("password file has no password")
# a YAML double-quoted scalar is a JSON string: safe for any character
print(json.dumps({"data": {key: os.environ["NR_TEMPLATE"].replace("@@PASSWORD@@", json.dumps(pw))}}))
PY
  local rc=("${PIPESTATUS[@]}")
  if [ "${rc[0]}" = 0 ] && [ "${rc[1]}" = 0 ]; then pass "New Relic integration entry $KEY installed"; else fail "could not install $KEY in $NR_CM"; fi
}

nr_remove_integration() {
  show "kubectl patch configmap $NR_CM -n $NR_NS   (removes $KEY)"
  if K get configmap "$NR_CM" -n "$NR_NS" -o "jsonpath={.data.${KEY//./\\.}}" 2>/dev/null | grep -q .; then
    printf '{"data":{"%s":null}}' "$KEY" | K patch configmap "$NR_CM" -n "$NR_NS" --type=merge --patch-file=/dev/stdin >/dev/null \
      && pass "New Relic integration entry $KEY removed" || fail "could not remove $KEY"
  else
    pass "New Relic integration entry $KEY not present (nothing to remove)"
  fi
}

nr_has_integration() { K get configmap "$NR_CM" -n "$NR_NS" -o "jsonpath={.data.${KEY//./\\.}}" 2>/dev/null | grep -q .; }

# nr_restart_agents: the agents read the ConfigMap at start (same as DEMO step "Restart New Relic agents").
nr_restart_agents() {
  show "kubectl rollout restart daemonset/$NR_DS -n $NR_NS && kubectl rollout status ... --timeout=180s"
  K rollout restart "daemonset/$NR_DS" -n "$NR_NS" >/dev/null 2>&1 || { fail "could not restart the New Relic agents"; return; }
  if kubectl rollout status "daemonset/$NR_DS" -n "$NR_NS" --timeout=180s >/dev/null 2>&1; then pass "New Relic agents restarted with the new configuration"; else fail "New Relic agents did not become ready within 180 s"; fi
}

# nr_agent_log_check <integration>: after a restart, look for this integration's errors for this host.
nr_agent_log_check() {
  local integ="$1" lines
  show "sleep 45; kubectl logs -n $NR_NS daemonset/$NR_DS --all-containers --since=2m | grep $integ | grep -i error"
  sleep 45
  lines="$(K logs -n "$NR_NS" "daemonset/$NR_DS" --all-containers --since=2m 2>/dev/null | grep -i "$integ" | grep -iE 'level=error|error' | grep -F "$HOST" | tail -3)"
  if [ -n "$lines" ]; then
    warn "$integ reports errors for $HOST (last lines below); data may not reach New Relic"
    printf '%s\n' "$lines" | sed -E 's/(password|PASSWORD)[=:][^ ,]*/\1=***/g; s/^/    /'
  else
    pass "$integ: no errors for $HOST in the agent log (data arrives in New Relic within a few minutes)"
  fi
}

nr_state_write() {
  mkdir -p "$NR_STATE_DIR"
  printf '{\n  "status": "REGISTERED",\n  "database": "%s",\n  "engine": "%s",\n  "address": "%s:%s",\n  "verified_at": "%s"\n}\n' \
    "$CDB_NAME" "$1" "$HOST" "$CDB_PORT" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$STATE_FILE.tmp" && mv "$STATE_FILE.tmp" "$STATE_FILE"
}
nr_state_remove() { rm -f "$STATE_FILE"; }

nr_monitor_json() {  # nr_monitor_json <registered true|false> <collector text>
  printf 'MONITOR_JSON {"tool":"newrelic","registered":%s,"collector":"%s"}\n' "$1" "$2"
}
