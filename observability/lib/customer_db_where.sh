#!/usr/bin/env bash
###############################################################################
# observability/lib/customer_db_where.sh -- where a customer-database check runs.
# Shared by every engine's customer_db.sh (MySQL, PostgreSQL; MongoDB and Sybase ASE
# next) and by every tool (PMM now; New Relic and Splunk next), so all of them check
# a customer database the same way.
#
#   cdb_read_password <file>     -> PASS (from CUSTOMER_DB_PASS_B64; never printed)
#   cdb_choose_place <client> <host>
#        Finds the first place that has the database client, in this order:
#          1. the tool's server pod ($POD/$PMM_CTR: PMM's collectors run there)
#          2. any other running pod in $NS, then in $CDB_EXTRA_NAMESPACES
#          3. this host (the Mac, Linux VM or WSL where RunShore runs)
#        Sets CDB_PLACE (pod|otherpod|host|""), CDB_PLACE_TEXT, CDB_ADDR.
#   cdb_net_check <host> <port>  -> repeats the TCP check from that same place
#   cdb_run <PWVAR> <client> [args]
#        Runs the client at that place. The password goes in on stdin into the
#        variable PWVAR (MYSQL_PWD, PGPASSWORD): never on a command line.
#        On this host, personal client settings are switched off (PGPASSFILE,
#        PGSERVICEFILE, PGOPTIONS); MySQL callers pass --no-defaults, because a
#        password in ~/.my.cnf would otherwise win over MYSQL_PWD.
#
# The caller defines pass/warn/fail/show and NS, POD, PMM_CTR.
###############################################################################

cdb_read_password() {
  local f="$1" enc
  if [ ! -e "$f" ]; then
    fail "the stored password file is missing ($(basename "$(dirname "$f")")/$(basename "$f")). Use Edit to enter the password again."; return 1
  elif [ ! -r "$f" ]; then
    fail "the stored password file exists but user $(id -un) cannot read it (owner: $(stat -c %U "$f" 2>/dev/null || stat -f %Su "$f")). Use Edit to enter the password again."; return 1
  fi
  # GNU base64 (Linux, WSL) and macOS base64 both take --decode; older macOS only -D.
  enc="$(sed -n 's/^CUSTOMER_DB_PASS_B64=//p' "$f" | head -1 | tr -d '\r\n ')"
  PASS="$(printf '%s' "$enc" | base64 --decode 2>/dev/null || printf '%s' "$enc" | base64 -D 2>/dev/null)"
  [ -n "$PASS" ] || { fail "the stored password cannot be read. Remove and add the database again."; return 1; }
}

_cdb_has() {  # _cdb_has <ns> <pod> <ctr> <client>
  kubectl exec -n "$1" "$2" -c "$3" -- sh -c "command -v $4" >/dev/null 2>&1
}

cdb_choose_place() {
  local client="$1" host="$2" ns p c
  CDB_PLACE=""; CDB_PLACE_TEXT=""; CDB_PNS=""; CDB_PPOD=""; CDB_PCTR=""; CDB_ADDR="$host"
  [ -n "${NO_PMM:-}" ] || show "kubectl exec $POD -c $PMM_CTR -- sh -c 'command -v $client'   (is there a $client client in the server pod?)"  # runshore-cdb-pmm-optional-v1:show
  if [ -z "${NO_PMM:-}" ] && _cdb_has "$NS" "$POD" "$PMM_CTR" "$client"; then  # runshore-cdb-pmm-optional-v1:serverpod
    CDB_PLACE=pod; CDB_PNS="$NS"; CDB_PPOD="$POD"; CDB_PCTR="$PMM_CTR"
    CDB_PLACE_TEXT="the server pod $POD"
  else
    for ns in $([ -n "${NO_PMM:-}" ] || printf %s "$NS") ${CDB_EXTRA_NAMESPACES:-}; do  # runshore-cdb-pmm-optional-v1:namespaces (no PMM namespace)
      while IFS= read -r p; do
        [ -n "$p" ] && [ "$p" != "$POD" ] || continue
        c="$(kubectl get pod "$p" -n "$ns" -o jsonpath='{.spec.containers[0].name}' 2>/dev/null)"
        [ -n "$c" ] || continue
        show "kubectl exec -n $ns $p -c $c -- sh -c 'command -v $client'"
        if _cdb_has "$ns" "$p" "$c" "$client"; then
          CDB_PLACE=otherpod; CDB_PNS="$ns"; CDB_PPOD="$p"; CDB_PCTR="$c"
          CDB_PLACE_TEXT="the pod $p (namespace $ns)"; break 2
        fi
      done < <(kubectl get pods -n "$ns" --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null)
    done
  fi
  if [ -z "$CDB_PLACE" ] && command -v "$client" >/dev/null 2>&1; then
    CDB_PLACE=host; CDB_PLACE_TEXT="this host ($(uname -s))"
    # A Kubernetes service name only resolves inside the cluster; this host uses the service's cluster IP.
    if [[ "$host" =~ ^([a-z0-9-]+)\.([a-z0-9-]+)\.svc(\.cluster\.local)?$ ]]; then
      local cip
      show "kubectl get svc ${BASH_REMATCH[1]} -n ${BASH_REMATCH[2]} -o jsonpath={.spec.clusterIP}   (cluster name -> cluster IP for this host's client)"
      cip="$(kubectl get svc "${BASH_REMATCH[1]}" -n "${BASH_REMATCH[2]}" -o jsonpath='{.spec.clusterIP}' 2>/dev/null)"
      if [[ "$cip" =~ ^[0-9.]+$ ]]; then CDB_ADDR="$cip"; else warn "could not find the cluster IP of $host; trying the name"; fi
    fi
  fi
  if [ -n "$CDB_PLACE" ]; then pass "Login check runs in $CDB_PLACE_TEXT (first place with a $client client)"; fi
  return 0
}

cdb_net_check() {  # the server pod was already checked by the caller (step 1)
  local h="$1" port="$2"
  case "$CDB_PLACE" in
    pod) return 0;;
    otherpod)
      if ! kubectl exec -n "$CDB_PNS" "$CDB_PPOD" -c "$CDB_PCTR" -- sh -c 'command -v bash && command -v timeout' >/dev/null 2>&1; then
        warn "Network re-check from $CDB_PPOD skipped (no bash/timeout there); the login check still shows whether it connects"; return 0
      fi
      show "kubectl exec -n $CDB_PNS $CDB_PPOD -c $CDB_PCTR -- bash -c '</dev/tcp/$h/$port'   (network check from the same place as the login check)"
      if kubectl exec -n "$CDB_PNS" "$CDB_PPOD" -c "$CDB_PCTR" -- bash -c "timeout 5 bash -c '</dev/tcp/$h/$port'" >/dev/null 2>&1; then
        pass "Network: $CDB_PPOD reaches $h:$port"
      else
        fail "Network: $CDB_PPOD cannot reach $h:$port"; return 1
      fi;;
    host)
      if ! command -v nc >/dev/null 2>&1; then warn "Network re-check from this host skipped (no nc)"; return 0; fi
      show "nc -z -w 5 $CDB_ADDR $port   (network check from the same place as the login check)"
      if nc -z -w 5 "$CDB_ADDR" "$port" >/dev/null 2>&1; then pass "Network: this host reaches $CDB_ADDR:$port"
      else fail "Network: this host cannot reach $CDB_ADDR:$port"; return 1; fi;;
  esac
}

cdb_run() {
  local pwvar="$1"; shift
  # sh -c: read the password from stdin into the named variable, export it, then run the client.
  local inner='IFS= read -r v; export "$0=$v"; unset v; exec "$@"'
  case "$CDB_PLACE" in
    pod|otherpod)
      printf '%s\n' "$PASS" | kubectl exec -i -n "$CDB_PNS" "$CDB_PPOD" -c "$CDB_PCTR" -- sh -c "$inner" "$pwvar" "$@";;
    host)
      printf '%s\n' "$PASS" | env -u PGOPTIONS -u PGSERVICE PGPASSFILE=/dev/null PGSERVICEFILE=/dev/null sh -c "$inner" "$pwvar" "$@";;
    *) echo "no database client available" >&2; return 127;;
  esac
}

cdb_masked() {  # cdb_masked "<text>": the stored password and any URL credentials replaced by ***
  # Masks instead of dropping lines: pmm-admin's usage text mentions --password, and dropping those
  # lines hid the real error. Pure bash for the password (it never goes on a command line).
  local t="$1"
  [ -n "${PASS:-}" ] && t="${t//"$PASS"/***}"
  printf '%s\n' "$t" | sed -E 's#//[^@/[:space:]]*@#//***@#g'
}
cdb_reason() {  # cdb_reason "<tool output>": the first lines that state an error (not usage or flag lists)
  cdb_masked "$1" | grep -vE '^[[:space:]]*$|^[[:space:]]+-|^[[:space:]]*(Usage|Flags|Args|Global Flags)' | head -3 | tr '\n' ' ' | sed 's/ *$//'
}
