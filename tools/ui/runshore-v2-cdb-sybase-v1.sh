#!/usr/bin/env bash
# =============================================================================
# runshore-v2-cdb-sybase-v1.sh
# RUN ON: Mac (Terminal), in any folder.
#
# 1. Sybase ASE customer databases (runshore-cdb-sybase-v1):
#    observability/pmm/registration/remote/sybase/customer_db.sh   (new: Test with FreeTDS tsql, TDS 5.0,
#        password on stdin "-P -"; mon_role only, no sa_role/sso_role/oper_role; reads monitoring and
#        SSL settings; PMM does not support ASE -- New Relic and Splunk registration comes separately)
#    ui/backend/routes/observe_customer_databases_store.go (+ its test, + the handler test): sybase accepted
#    ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx: "Sybase ASE" (no "coming"), its help text
# 2. Connection result (runshore-connection-result): Monitor / Discover / Activity / Assess / Unregister no
#    longer overwrite a database's connection result; only Test and Register (the actions that log in).
#    ui/backend/routes/observe_customer_databases.go (+ new test observe_customer_connection_result_test.go)
# Then: npm run build, rebuild + restart RunShore if you agree (stop the Linux VM first if it runs),
# and -- if you agree -- add customer database spring-sybase (customer spring, 192.168.0.120:5000,
# runshore_monitor; the password is read from the laptop's ~/.runshore-customer/sybase-monitor.env and
# sent on stdin, never shown) and run its Test.
# Checks: SHA-256, backup, bash -n, go vet + go test; restored on failure.
# Idempotent. Nothing committed. Output logged and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
NF=7
F1="observability/pmm/registration/remote/sybase/customer_db.sh"; O1="ABSENT"; N1="4411fc7ccd8bd66ecd46f72e532641715dd4a4f747a5d2254227e5ec86b6c342"
F2="ui/backend/routes/observe_customer_databases.go"; O2="bbe629b6eff35d30beb2022c1ea04b0eda7db7894b9487fb2f79b76d0bac3485"; N2="655b43ba64caf8abe15988547559379fe2e21f7be9ac96fe501873c5ecfd45ba"
F3="ui/backend/routes/observe_customer_connection_result_test.go"; O3="ABSENT"; N3="83f1685667015c17f1732fb09dc0ccb4c196005cfba49da689620eb9fd7f09d6"
F4="ui/backend/routes/observe_customer_databases_store.go"; O4="7b91ed72051d5ed72e187fdc20e1bd092ca249460c9da7d1ed7677d1fc0bf78d"; N4="47f3b2b343ad15b45d7b49a76f0a7d3edbc3f76b99f98e5643d1a544e5aa809b"
F5="ui/backend/routes/observe_customer_databases_store_test.go"; O5="a5a76889a7eb4d382ebcd1abe85ae50e4dcdb89bac4f36d01e848d1f8feb07de"; N5="7e6b572a3e758c506c30b468118997577f3f089bbbe845e7c82f5a799334193d"
F6="ui/backend/routes/observe_customer_databases_test.go"; O6="b21df5f9a0538ebf911c7ee3980b975064d1e2bea27f2b628575174a94b5f965"; N6="b8201be41ca42623baaafdebbd5bf1b7668c8d6cd671fd7ed4b159dd2c826d94"
F7="ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx"; O7="7901da0b13c708478967cabbedbc39b1e9ed7b5c9a75c0fc48c7a5e3199f1abe"; N7="c273633d27ae7536001a0cf280cc6f2934e59e40bf9ccd1cd434d0fca4736fbb"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$REPO/logs/backups/cdb-sybase-v1-$TS"
LOGDIR="$REPO/logs/ui-changes"; LOG="$LOGDIR/cdb-sybase-v1-$TS.log"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-inst.XXXXXX")"
APPLIED=0
mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1
run()  { echo "+ $*"; "$@"; }
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a; [ "$a" = "y" ]; }
sha()  { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -c1-64; else sha256sum "$1" | cut -c1-64; fi; }
restore() { local i f o; for i in $(seq 1 $NF); do f="F$i"; o="O$i"
  if [ "${!o}" = ABSENT ]; then [ -e "$REPO/${!f}" ] && mv "$REPO/${!f}" "$BACKUP/new-file-$i.removed" && echo "  removed new file ${!f} (kept in the backup folder)"
  elif [ -e "$BACKUP/$i" ]; then cp -p "$BACKUP/$i" "$REPO/${!f}" && echo "  restored ${!f}"; fi; done; }
finish() {
  local rc=$?
  if [ "$APPLIED" = "1" ] && [ "$rc" != "0" ]; then echo; echo "=== FAILED (exit $rc): restoring the files ==="; restore; fi
  rm -rf "$WORK"; echo; echo "Log: $LOG"
  if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi
}
trap finish EXIT
cat > "$WORK/1" <<'RS_EOF_1'
#!/usr/bin/env bash
# observability/pmm/registration/remote/sybase/customer_db.sh
# Test (and the other adapter actions) for a CUSTOMER-OWNED SAP ASE. Called by the RunShore backend.
# Same actions and output protocol as remote/mysql|postgresql|mongodb/customer_db.sh (the adapter
# contract). Read-only: it never writes to the customer database.
#
# PMM does not support SAP ASE: Sybase databases are monitored by New Relic and Splunk only. So
# register / unregister / monitor here say what applies; New Relic and Splunk registration for customer
# databases is built separately. discover and activity are not available for ASE yet.
#
# Usage: customer_db.sh test|register|unregister|discover|activity|monitor
# Input (environment, set by the backend):
#   CDB_NAME CDB_CUSTOMER CDB_LOCATION(this|another) CDB_HOST CDB_PORT CDB_USER
#   CDB_SECRET_FILE   file with CUSTOMER_DB_PASS_B64=<base64 password> (mode 600)
# Output protocol: CHECK PASS|WARN|FAIL <text>, ADDRESS <host:port>, RESULT=OK|FAIL, MONITOR_JSON {...}
# Client: FreeTDS tsql (TDS 5.0). The password reaches tsql on stdin ("-P -"), never on a command line.
# Monitoring account (version 1's New Relic registration): mon_role only. sa_role, sso_role and
# oper_role are refused.
set -u
ACTION="${1:-}"
case "$ACTION" in test|register|unregister|discover|activity|monitor) ;; *) echo "usage: $0 test|register|unregister|discover|activity|monitor"; echo "RESULT=FAIL"; exit 2;; esac
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
FAILS=0
pass() { echo "CHECK PASS $*"; }
warn() { echo "CHECK WARN $*"; }
fail() { echo "CHECK FAIL $*"; FAILS=$((FAILS+1)); }
show() { echo "  + $*"; }
finish() { [ "$FAILS" -eq 0 ] && echo "RESULT=OK" || echo "RESULT=FAIL"; exit 0; }
. "$R/observability/lib/customer_db_where.sh"   # runshore-cdb-where-v1: shared "where the check runs"

case "$ACTION" in
  discover|activity)
    fail "$ACTION is not available for Sybase ASE yet (MySQL and PostgreSQL only)."; finish;;
  register)
    fail "PMM does not support Sybase ASE. Sybase registers with New Relic and Splunk; registration for customer databases is not built yet."; finish;;
  unregister)
    pass "Not registered in PMM (PMM does not support Sybase ASE): nothing to remove."; finish;;
  monitor)
    warn "PMM does not monitor Sybase ASE. New Relic and Splunk monitoring for customer databases is not built yet."
    echo 'MONITOR_JSON {"registered":false,"agents":[],"up":null,"last_sample":null}'; finish;;
esac

for v in CDB_NAME CDB_CUSTOMER CDB_LOCATION CDB_PORT CDB_USER CDB_SECRET_FILE; do
  [ -n "${!v:-}" ] || { fail "missing input $v"; finish; }
done
[[ "$CDB_NAME" =~ ^[a-z0-9][a-z0-9-]{1,40}$ ]] || { fail "invalid name"; finish; }
[[ "$CDB_PORT" =~ ^[0-9]{1,5}$ ]] || { fail "invalid port"; finish; }
[[ "$CDB_USER" =~ ^[A-Za-z0-9_]{1,30}$ ]] || { fail "invalid account name (ASE logins: letters, digits, underscore)"; finish; }

# ---- address --------------------------------------------------------------------------
if [ "$CDB_LOCATION" = this ]; then
  show "kubectl get nodes (InternalIP of this machine)"
  HOST="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null)"
  [ -n "$HOST" ] || { fail "cannot work out this machine's address from Kubernetes"; finish; }
  pass "This machine is $HOST as seen from RunShore's cluster"
else
  HOST="${CDB_HOST:-}"
  [[ "$HOST" =~ ^[A-Za-z0-9.:-]{1,253}$ ]] || { fail "invalid host"; finish; }
fi
echo "ADDRESS $HOST:$CDB_PORT"
cdb_read_password "$CDB_SECRET_FILE" || finish

# ---- 1. network from inside RunShore's cluster (where New Relic and Splunk collectors run) ----
show "kubectl get pods -A (a running pod to test TCP from inside the cluster)"
read -r CNS CPOD < <(kubectl get pods -A --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' 2>/dev/null \
  | grep -E '^(pmm|newrelic|splunk|observability) ' | head -1)
if [ -n "${CPOD:-}" ]; then
  show "kubectl exec -n $CNS $CPOD -- bash -c '</dev/tcp/$HOST/$CDB_PORT'   (TCP from inside RunShore's cluster)"
  if kubectl exec -n "$CNS" "$CPOD" -- bash -c "timeout 5 bash -c '</dev/tcp/$HOST/$CDB_PORT'" >/dev/null 2>&1; then
    pass "Network: RunShore's cluster reaches $HOST:$CDB_PORT"
  else
    fail "Network: RunShore's cluster cannot reach $HOST:$CDB_PORT (ASE not listening on that address, or a firewall/port forward is missing)"; finish
  fi
else
  warn "Network from inside RunShore's cluster not checked: no observability pod is running"
fi

# ---- 2. login, rights, monitoring, TLS: one read-only tsql session --------------------------
# Where the login check runs (shared helper): a pod with tsql if any, otherwise this host (the Mac).
NS="${CNS:-pmm}"; POD="${CPOD:-none}"
PMM_CTR="$(kubectl get pod "$POD" -n "$NS" -o jsonpath='{.spec.containers[0].name}' 2>/dev/null)"; PMM_CTR="${PMM_CTR:-none}"
cdb_choose_place tsql "$HOST"
if [ -z "$CDB_PLACE" ]; then fail "No Sybase client here (FreeTDS tsql): install FreeTDS (brew install freetds)."; finish; fi
cdb_net_check "$HOST" "$CDB_PORT" || finish
SQL_HOST="$CDB_ADDR"
read -r -d '' SQL <<'SQL_EOF'
select 'RS_VERSION=' + @@version
go
select 'RS_ROLES=' + show_role()
go
select 'RS_MON=' + convert(varchar(10), value) from master..sysconfigures where name = 'enable monitoring'
go
select 'RS_SSL=' + convert(varchar(10), value) from master..sysconfigures where name = 'enable ssl'
go
exit
SQL_EOF
show "tsql -H $SQL_HOST -p $CDB_PORT -U $CDB_USER -P - -o q   (TDS 5.0, from $CDB_PLACE_TEXT; password on stdin, not shown; read-only: version, own roles, two settings)"
# The password is read on stdin into CDB_SYB_PWD by cdb_run, then fed to tsql's own stdin ("-P -"),
# followed by the read-only SQL.
OUT="$(cdb_run CDB_SYB_PWD sh -c '{ printf "%s\n" "$CDB_SYB_PWD"; printf "%s\n" "$1"; } | TDSVER=5.0 tsql -H "$2" -p "$3" -U "$4" -P - -o q' sh "$SQL" "$SQL_HOST" "$CDB_PORT" "$CDB_USER" 2>&1)"
val() { printf '%s\n' "$OUT" | sed -n "s/.*$1=//p" | head -1 | sed 's/[[:space:]]*$//'; }
VER="$(val RS_VERSION)"
if [ -z "$VER" ]; then
  case "$OUT" in
    *[Ll]ogin\ failed*|*[Aa]uthentication*|*"Login incorrect"*) fail "Login: $CDB_USER was refused (wrong password, or the login does not exist)";;
    *) fail "Login failed: $(cdb_reason "$OUT")";;
  esac
  finish
fi
pass "Login: $CDB_USER accepted ($(printf '%s' "$VER" | cut -d/ -f1-2))"
ROLES="$(val RS_ROLES)"
BAD=""; for r in sa_role sso_role oper_role replication_role sybase_ts_role; do case " $ROLES " in *" $r "*|*"$r"*) BAD="${BAD:+$BAD, }$r";; esac; done
if [ -n "$BAD" ]; then fail "Rights: $CDB_USER has $BAD. Use a login with mon_role only (version 1's monitoring login)."
elif printf '%s' "$ROLES" | grep -q mon_role; then pass "Rights: $CDB_USER has mon_role only (cannot change data or settings)"
else fail "Rights: $CDB_USER has no mon_role: monitoring tables (MDA) are not readable. Grant: sp_role \"grant\", mon_role, $CDB_USER"; fi
case "$(val RS_MON)" in
  1) pass "Monitoring is on (enable monitoring = 1): New Relic and Splunk can read the MDA tables";;
  0) warn "Monitoring is off (enable monitoring = 0): New Relic and Splunk will have little to read";;
  *) warn "The monitoring setting could not be read";;
esac
case "$(val RS_SSL)" in
  1) pass "TLS: ASE has SSL enabled (enable ssl = 1)";;
  *) warn "TLS: ASE does not have SSL enabled yet: this connection is not encrypted (the customer site's TLS step is pending)";;
esac
[ "$ACTION" = test ] && finish
finish
RS_EOF_1
cat > "$WORK/2" <<'RS_EOF_2'
package routes

// dbplat-observe-api: HTTP handlers for OBSERVE customer databases.
// Storage, validation and the script protocol are in observe_customer_databases_store.go.

import (
	"encoding/json"
	"net/http"
	"os"
	"strings"
	"time"

	"database-assessment-platform/state"

	"github.com/gin-gonic/gin"
)

// demoDatabaseSource finds the demo databases RunShore deployed (a variable so tests can replace it).
var demoDatabaseSource = state.DemoDatabases

// RegisterObserveCustomerDatabases wires the OBSERVE customer database API.
func RegisterObserveCustomerDatabases(r *gin.Engine) {
	g := r.Group("/api/v1/observe/customer-databases")
	g.GET("", listCustomerDatabasesHandler)
	g.POST("", addCustomerDatabaseHandler)
	g.DELETE("/:name", removeCustomerDatabaseHandler)
	g.PUT("/:name", editCustomerDatabaseHandler)
	g.POST("/:name/:action", customerDatabaseActionHandler)
	g.GET("/:name/discover", getCustomerDatabaseDiscoveryHandler)
	g.GET("/:name/activity", getCustomerDatabaseActivityHandler)
	g.GET("/:name/assess", getCustomerDatabaseAssessmentHandler)
}

// getCustomerDatabaseAssessmentHandler returns the last saved assessment.
func getCustomerDatabaseAssessmentHandler(c *gin.Context) {
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	a, err := loadCustomerDBAssessment(root, c.Param("name"))
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "No assessment yet. Press Run assessment."})
		return
	}
	c.JSON(http.StatusOK, gin.H{"assessment": a})
}

// runCustomerDBAssessment takes a fresh Discover and Activity reading (both
// read-only, both saved like their own screens do), then builds the report.
func runCustomerDBAssessment(root string, rec customerDB) ([]customerDBCheck, *customerDBAssessment, string) {
	checks, result, _, out := runCustomerDBScript(root, rec, "discover")
	if result != "OK" {
		return checks, nil, "Discovery did not complete."
	}
	inv, acc := parseCustomerDBDiscover(out)
	if inv == nil {
		return checks, nil, "The discovery result could not be read."
	}
	_ = saveCustomerDBDiscovery(root, customerDBDiscovery{Name: rec.Name, Inventory: inv, Accounts: acc, Checks: checks})
	aChecks, aResult, _, aOut := runCustomerDBScript(root, rec, "activity")
	for _, ch := range aChecks {
		if ch.Status != "PASS" || strings.HasPrefix(ch.Text, "Activity") {
			checks = append(checks, ch)
		}
	}
	if aResult != "OK" {
		return checks, nil, "The activity reading did not complete."
	}
	act := parseCustomerDBActivity(aOut)
	if act == nil {
		return checks, nil, "The activity reading could not be read."
	}
	_ = saveCustomerDBActivity(root, customerDBActivity{Name: rec.Name, Activity: act, Checks: aChecks})
	if rec.Engine != "mysql" {
		return checks, nil, "Assessment rules exist for MySQL only in this version; PostgreSQL rules arrive next. Discover and Activity already work for " + rec.Name + "."
	}
	a := assessMySQL(inv, acc, act, time.Now())
	a.Name, a.Customer = rec.Name, rec.Customer
	if err := saveCustomerDBAssessment(root, a); err != nil {
		checks = append(checks, customerDBCheck{Status: "WARN", Text: "report shown but not saved: " + err.Error()})
	}
	checks = append(checks, customerDBCheck{Status: "PASS", Text: "Assessment built: " + a.Summary})
	return checks, &a, ""
}

// getCustomerDatabaseActivityHandler returns the last saved Activity reading.
func getCustomerDatabaseActivityHandler(c *gin.Context) {
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	a, err := loadCustomerDBActivity(root, c.Param("name"))
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "No reading yet. Press Take a reading."})
		return
	}
	c.JSON(http.StatusOK, gin.H{"activity": a})
}

// getCustomerDatabaseDiscoveryHandler returns the last saved Discover result.
func getCustomerDatabaseDiscoveryHandler(c *gin.Context) {
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	d, err := loadCustomerDBDiscovery(root, c.Param("name"))
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "Not discovered yet. Press Run discovery."})
		return
	}
	c.JSON(http.StatusOK, gin.H{"discovery": d})
}

func listCustomerDatabasesHandler(c *gin.Context) {
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	customerDBMu.Lock()
	list, err := loadCustomerDBs(root)
	customerDBMu.Unlock()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	// DEMO lists what is deployed: a saved demo record whose engine is gone is hidden (kept on disk).
	demos := demoDatabaseSource()
	views := append(customerDBViews(visibleCustomerDBs(list, demos)), demoDBViews(list, demos)...)
	c.JSON(http.StatusOK, gin.H{"databases": views})
}

func addCustomerDatabaseHandler(c *gin.Context) {
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	var in customerDBInput
	if err := c.ShouldBindJSON(&in); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "The request could not be read."})
		return
	}
	in.Customer = strings.TrimSpace(in.Customer)
	in.Host = strings.TrimSpace(in.Host)
	in.User = strings.TrimSpace(in.User)
	in.Environment = strings.TrimSpace(in.Environment)
	in.Owner = normaliseDBOwner(strings.TrimSpace(in.Owner))
	in.Database = normaliseCustomerDBDatabase(in.Engine, in.Database)
	if in.Location == "this" {
		in.Host = ""
	}

	customerDBMu.Lock()
	defer customerDBMu.Unlock()
	list, err := loadCustomerDBs(root)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	if problem := validateCustomerDB(in, list); problem != "" {
		status := http.StatusBadRequest
		if strings.Contains(problem, "already exists") {
			status = http.StatusConflict
		}
		c.JSON(status, gin.H{"error": problem})
		return
	}
	if err := writeCustomerDBSecret(root, in.Name, in.Password); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not store the password: " + err.Error()})
		return
	}
	rec := in.customerDB
	rec.Registered, rec.LastChecked, rec.LastResult, rec.Address = false, "", "", ""
	list = append(list, rec)
	if err := saveCustomerDBs(root, list); err != nil {
		_ = os.Remove(customerDBSecretPath(root, in.Name))
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not save: " + err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"message": "Saved " + rec.Name + ". Next: Test, then Register.", "database": rec})
}

func removeCustomerDatabaseHandler(c *gin.Context) {
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	name := c.Param("name")
	customerDBMu.Lock()
	defer customerDBMu.Unlock()
	list, err := loadCustomerDBs(root)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	idx := -1
	for i, db := range list {
		if db.Name == name {
			idx = i
		}
	}
	if idx < 0 {
		c.JSON(http.StatusNotFound, gin.H{"error": "No customer database called " + name + "."})
		return
	}
	if list[idx].Registered {
		c.JSON(http.StatusConflict, gin.H{"error": "Unregister " + name + " first."})
		return
	}
	list = append(list[:idx], list[idx+1:]...)
	if err := saveCustomerDBs(root, list); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	removeCustomerDBData(root, name)
	c.JSON(http.StatusOK, gin.H{"message": "Removed " + name + " (its stored password and saved readings)."})
}

func customerDatabaseActionHandler(c *gin.Context) {
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	name, action := c.Param("name"), c.Param("action")
	if !customerDBActions[action] {
		c.JSON(http.StatusForbidden, gin.H{"error": "OBSERVE only tests, registers and unregisters customer databases. '" + action + "' is not allowed."})
		return
	}

	customerDBMu.Lock()
	list, err := loadCustomerDBs(root)
	customerDBMu.Unlock()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	var rec *customerDB
	for i := range list {
		if list[i].Name == name {
			rec = &list[i]
		}
	}
	if rec == nil && isDemoDBName(name) {
		c.JSON(http.StatusConflict, gin.H{"error": name + " is a demo database RunShore deployed. Test, register, discover, activity, assess and monitor for demo databases arrive in the next step."})
		return
	}
	if rec == nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "No customer database called " + name + "."})
		return
	}
	if !dbActionAllowed(rec.Owner, action) {
		c.JSON(http.StatusForbidden, gin.H{"error": dbActionRefusal(rec.Owner, action)})
		return
	}

	migrateCustomerDBSecret(root, name)
	if action == "assess" {
		checks, assessment, problem := runCustomerDBAssessment(root, *rec)
		customerDBMu.Lock()
		if latest, err := loadCustomerDBs(root); err == nil {
			for i := range latest {
				if latest[i].Name == name && actionSetsConnectionResult(action) { // runshore-connection-result: Assess does not
					latest[i].LastChecked = time.Now().Format("2006-01-02 15:04")
					latest[i].LastResult = map[bool]string{true: "FAIL", false: "OK"}[problem != ""]
				}
			}
			_ = saveCustomerDBs(root, latest)
		}
		customerDBMu.Unlock()
		if problem != "" {
			c.JSON(http.StatusUnprocessableEntity, gin.H{"error": problem, "checks": checks})
			return
		}
		c.JSON(http.StatusOK, gin.H{"message": "Assessment completed for " + name + ".", "checks": checks, "assessment": assessment})
		return
	}
	checks, result, address, output := runCustomerDBScript(root, *rec, action)

	var discovery *customerDBDiscovery
	var activity *customerDBActivity
	var monitor json.RawMessage
	var collectors []collectorStatus
	if action == "monitor" {
		monitor = parseCustomerDBJSONLine(output, "MONITOR_JSON ")
		// One line per observability tool (PMM, New Relic, Splunk, ...) for the Collector box.
		collectors = customerDBCollectors(rec.Engine, monitor)
	}
	if action == "activity" && result == "OK" {
		act := parseCustomerDBActivity(output)
		if act == nil {
			result = "FAIL"
			checks = append(checks, customerDBCheck{Status: "FAIL", Text: "the activity reading could not be read"})
		} else {
			activity = &customerDBActivity{Name: name, Activity: act, Checks: checks}
			if err := saveCustomerDBActivity(root, *activity); err != nil {
				checks = append(checks, customerDBCheck{Status: "WARN", Text: "result shown but not saved: " + err.Error()})
			}
		}
	}
	if action == "discover" && result == "OK" {
		inv, acc := parseCustomerDBDiscover(output)
		if inv == nil {
			result = "FAIL"
			checks = append(checks, customerDBCheck{Status: "FAIL", Text: "the discovery result could not be read"})
		} else {
			discovery = &customerDBDiscovery{Name: name, Inventory: inv, Accounts: acc, Checks: checks}
			if err := saveCustomerDBDiscovery(root, *discovery); err != nil {
				checks = append(checks, customerDBCheck{Status: "WARN", Text: "result shown but not saved: " + err.Error()})
			}
		}
	}

	customerDBMu.Lock()
	defer customerDBMu.Unlock()
	list, err = loadCustomerDBs(root)
	if err == nil {
		for i := range list {
			if list[i].Name != name {
				continue
			}
			// runshore-connection-result: only the actions that log in (Test, Register) set the
			// connection result. Monitor, Discover, Activity and Unregister report their own outcome;
			// a failed Monitor check on a database not yet registered must not block registering it.
			if actionSetsConnectionResult(action) {
				list[i].LastChecked = time.Now().Format("2006-01-02 15:04")
				list[i].LastResult = result
			}
			if address != "" {
				list[i].Address = address
			}
			if result == "OK" && action == "register" {
				list[i].Registered = true
			}
			if result == "OK" && action == "unregister" {
				list[i].Registered = false
			}
		}
		_ = saveCustomerDBs(root, list)
	}

	if result != "OK" {
		msg := actionLabel(action) + " did not complete."
		if len(checks) == 0 {
			msg = actionLabel(action) + " failed: " + customerDBLastLines(output, 3)
		}
		c.JSON(http.StatusUnprocessableEntity, gin.H{"error": msg, "checks": checks, "monitor": monitor, "collectors": collectors})
		return
	}
	c.JSON(http.StatusOK, gin.H{"message": actionLabel(action) + " completed for " + name + ".", "checks": checks, "discovery": discovery, "activity": activity, "monitor": monitor, "collectors": collectors})
}

// editCustomerDatabaseHandler changes host, port, account, password or customer
// of a saved database. A registered database must be unregistered first, so PMM
// never keeps watching an old address.
func editCustomerDatabaseHandler(c *gin.Context) {
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	name := c.Param("name")
	var e customerDBEdit
	if err := c.ShouldBindJSON(&e); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "The request could not be read."})
		return
	}
	customerDBMu.Lock()
	defer customerDBMu.Unlock()
	list, err := loadCustomerDBs(root)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	idx := -1
	for i, db := range list {
		if db.Name == name {
			idx = i
		}
	}
	if idx < 0 {
		c.JSON(http.StatusNotFound, gin.H{"error": "No customer database called " + name + "."})
		return
	}
	if list[idx].Registered {
		c.JSON(http.StatusConflict, gin.H{"error": "Unregister " + name + " first, then edit it."})
		return
	}
	updated, problem := applyCustomerDBEdit(list[idx], e)
	if problem != "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": problem})
		return
	}
	if e.Password != "" {
		if err := writeCustomerDBSecret(root, name, e.Password); err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not store the password: " + err.Error()})
			return
		}
		_ = os.Remove(customerDBLegacySecretPath(root, name))
	}
	list[idx] = updated
	if err := saveCustomerDBs(root, list); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not save: " + err.Error()})
		return
	}
	msg := "Saved changes to " + name + "."
	if e.Password != "" {
		msg += " New password stored."
	}
	c.JSON(http.StatusOK, gin.H{"message": msg + " Next: Test, then Register.", "database": updated})
}

// actionSetsConnectionResult: the actions whose outcome is the database's connection result
// (LastResult / LastChecked) -- the ones that log in to the database.
func actionSetsConnectionResult(action string) bool {
	return action == "test" || action == "register"
}
RS_EOF_2
cat > "$WORK/3" <<'RS_EOF_3'
package routes

import "testing"

// runshore-connection-result: a Monitor / Discover / Activity / Assess / Unregister outcome must not
// overwrite the connection result (a failed Monitor check on an unregistered database blocked Register).
func TestActionSetsConnectionResult(t *testing.T) {
	for action, want := range map[string]bool{
		"test": true, "register": true,
		"monitor": false, "discover": false, "activity": false, "assess": false, "unregister": false,
	} {
		if got := actionSetsConnectionResult(action); got != want {
			t.Errorf("actionSetsConnectionResult(%q) = %v, want %v", action, got, want)
		}
	}
}
RS_EOF_3
cat > "$WORK/4" <<'RS_EOF_4'
package routes

// dbplat-observe-api: OBSERVE mode, customer-owned databases.
//
// RunShore only ever reads customer databases. Every endpoint lives under
// /api/v1/observe/ so the BUILD / OBSERVE boundary sits at one prefix, and
// the only actions are test, register and unregister (no deploy, workload
// or destroy). The monitoring account must be read-only: the test script
// refuses accounts with write rights, and register runs the test first.
//
// Storage (both paths are git-ignored):
//   shared/runtime/observe/customer-databases.json   details, no passwords
//   shared/secrets/runtime/observe/<name>.env        password, mode 600 (own folder: no other tool writes here)
// The password is written once and never returned by the API.

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"database-assessment-platform/execution"

	"database-assessment-platform/state"
)

const (
	customerDBRegistry    = "shared/runtime/observe/customer-databases.json"
	customerDBSecretDir   = "shared/secrets/runtime/observe"
	customerDBLegacyDir   = "shared/secrets/runtime" // before 25 Nov 2026: customer-<name>.env
	customerDBScriptTmpl  = "observability/pmm/registration/remote/%s/customer_db.sh"
	customerDBTimeout     = 150 * time.Second
	customerDBDiscoverDir = "shared/runtime/observe/discover"
	customerDBActivityDir = "shared/runtime/observe/activity"
)

// customerDBEngines lists the engines OBSERVE accepts. Each follows the same contract (customer_db.sh
// per engine). runshore-cdb-mongodb-v1: MongoDB added. runshore-cdb-sybase-v1: SAP ASE added (Test with
// FreeTDS tsql; monitored by New Relic and Splunk, not PMM).
var customerDBEngines = map[string]bool{"mysql": true, "postgresql": true, "mongodb": true, "sybase": true}

// customerDBReserved are BUILD names; a customer database may never use one,
// so a BUILD action can never be pointed at a customer database by name.
var customerDBReserved = map[string]bool{
	"mysql": true, "postgres": true, "postgresql": true, "mongodb": true, "mongo": true,
	"sybase": true, "pmm": true, "newrelic": true, "splunk": true, "runshore": true,
}

var customerDBNamePattern = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{1,40}$`)
var customerDBHostPattern = regexp.MustCompile(`^[A-Za-z0-9.:\-]{1,253}$`)
var customerDBUserPattern = regexp.MustCompile(`^[A-Za-z0-9_.@\-]{1,64}$`)

// customerDBDatabasePattern is a database name PostgreSQL connects to (MySQL needs none).
var customerDBDatabasePattern = regexp.MustCompile(`^[A-Za-z0-9_][A-Za-z0-9_$\-]{0,62}$`)

// normaliseCustomerDBDatabase gives PostgreSQL its default database and clears the field for engines that do not use it.
func normaliseCustomerDBDatabase(engine, database string) string {
	database = strings.TrimSpace(database)
	if engine != "postgresql" {
		return ""
	}
	if database == "" {
		return "postgres"
	}
	return database
}

// customerDBRoot is a variable so tests can point it at a temporary folder.
var customerDBRoot = execution.RepositoryRoot

var customerDBMu sync.Mutex

type customerDB struct {
	Customer  string `json:"customer"`
	Name      string `json:"name"`
	Engine    string `json:"engine"`
	Direction string `json:"direction"`
	Location  string `json:"location"`
	Host      string `json:"host,omitempty"`
	Port      int    `json:"port"`
	// Database is the database to connect to (PostgreSQL; empty for MySQL).
	Database    string `json:"database,omitempty"`
	User        string `json:"user"`
	Registered  bool   `json:"registered"`
	LastChecked string `json:"lastChecked,omitempty"`
	LastResult  string `json:"lastResult,omitempty"`
	Address     string `json:"address,omitempty"`
	// Owner decides what RunShore may do (db_permissions.go); Environment is a report label only.
	Owner       string `json:"owner"`
	Environment string `json:"environment,omitempty"`
}

// customerDBView is a record as the screen gets it: plus its context (LIVE or DEMO).
// Deployed rows are RunShore's demo databases, found live (see demoDBViews); they
// are not stored, so Status and Where come from discovery.
type customerDBView struct {
	customerDB
	Context  string `json:"context"`
	Deployed bool   `json:"deployed,omitempty"`
	Status   string `json:"status,omitempty"`
	Where    string `json:"where,omitempty"`
}

// demoDBName is the name a deployed demo database has in RunShore: demo-<engine>.
func demoDBName(engine string) string { return "demo-" + engine }

// isDemoDBName reports whether name is a deployed demo database's name.
func isDemoDBName(name string) bool {
	for _, e := range []string{"mysql", "postgresql", "mongodb", "sybase"} {
		if name == demoDBName(e) {
			return true
		}
	}
	return false
}

// demoDBViews turns the demo databases RunShore deployed into list rows owned by
// RunShore (DEMO). A stored record with the same name wins.
func demoDBViews(stored []customerDB, demos []state.DemoDatabase) []customerDBView {
	taken := map[string]bool{}
	for _, db := range stored {
		taken[db.Name] = true
	}
	out := []customerDBView{}
	for _, d := range demos {
		name := demoDBName(d.Engine)
		if taken[name] {
			continue
		}
		rec := customerDB{Customer: "RunShore", Name: name, Engine: d.Engine, Direction: "deployed", Location: "this", Host: d.Location, Owner: OwnerRunShore, Environment: "test"}
		out = append(out, customerDBView{customerDB: rec, Context: dbContext(OwnerRunShore), Deployed: true, Status: d.Status, Where: d.Where})
	}
	return out
}

func customerDBViews(list []customerDB) []customerDBView {
	out := make([]customerDBView, 0, len(list))
	for _, db := range list {
		out = append(out, customerDBView{customerDB: db, Context: dbContext(db.Owner)})
	}
	return out
}

type customerDBInput struct {
	customerDB
	Password string `json:"password"`
}

type customerDBCheck struct {
	Status string `json:"status"`
	Text   string `json:"text"`
}

// customerDBActions is the complete list of things OBSERVE may do to a
// customer database. Anything else is refused.
var customerDBActions = map[string]bool{"test": true, "register": true, "unregister": true, "discover": true, "activity": true, "assess": true, "monitor": true}

func loadCustomerDBs(root string) ([]customerDB, error) {
	data, err := os.ReadFile(filepath.Join(root, customerDBRegistry))
	if errors.Is(err, os.ErrNotExist) {
		return []customerDB{}, nil
	}
	if err != nil {
		return nil, err
	}
	var list []customerDB
	if len(strings.TrimSpace(string(data))) == 0 {
		return []customerDB{}, nil
	}
	if err := json.Unmarshal(data, &list); err != nil {
		return nil, fmt.Errorf("customer database list is unreadable: %w", err)
	}
	for i := range list {
		list[i].Owner = normaliseDBOwner(list[i].Owner)
	}
	return list, nil
}

func saveCustomerDBs(root string, list []customerDB) error {
	path := filepath.Join(root, customerDBRegistry)
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	data, err := json.MarshalIndent(list, "", "  ")
	if err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, append(data, '\n'), 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func customerDBSecretPath(root, name string) string {
	return filepath.Join(root, customerDBSecretDir, name+".env")
}

func customerDBLegacySecretPath(root, name string) string {
	return filepath.Join(root, customerDBLegacyDir, "customer-"+name+".env")
}

// removeCustomerDBData deletes everything RunShore kept about a removed customer
// database: the password file (both locations) and the saved Discover, Activity
// and Assessment readings. Missing files are fine.
func removeCustomerDBData(root, name string) {
	for _, p := range []string{
		customerDBSecretPath(root, name),
		customerDBLegacySecretPath(root, name),
		customerDBDiscoverPath(root, name),
		customerDBActivityPath(root, name),
		customerDBAssessPath(root, name),
	} {
		_ = os.Remove(p)
	}
}

// migrateCustomerDBSecret moves a password file from the old place (shared with
// other tools' file names) to the OBSERVE folder. Only for databases in the list.
func migrateCustomerDBSecret(root, name string) {
	newPath := customerDBSecretPath(root, name)
	if _, err := os.Stat(newPath); err == nil {
		return
	}
	oldPath := customerDBLegacySecretPath(root, name)
	if _, err := os.Stat(oldPath); err != nil {
		return
	}
	if err := os.MkdirAll(filepath.Dir(newPath), 0o700); err != nil {
		return
	}
	if err := os.Rename(oldPath, newPath); err == nil {
		_ = os.Chmod(newPath, 0o600)
	}
}

func writeCustomerDBSecret(root, name, password string) error {
	path := customerDBSecretPath(root, name)
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	content := "# RunShore OBSERVE: monitoring account password for customer database " + name + "\n" +
		"# base64, so any character in the password is safe for the scripts\n" +
		"CUSTOMER_DB_PASS_B64=" + base64.StdEncoding.EncodeToString([]byte(password)) + "\n"
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		return err
	}
	return os.Chmod(path, 0o600)
}

// validateCustomerDB returns a plain-language problem, or "" when the input is usable.
func validateCustomerDB(in customerDBInput, existing []customerDB) string {
	if strings.TrimSpace(in.Customer) == "" || len(in.Customer) > 60 {
		return "Enter the customer name (up to 60 characters)."
	}
	if !customerDBNamePattern.MatchString(in.Name) {
		return "Name: 2-41 characters, lower case letters, digits and dashes."
	}
	if customerDBReserved[in.Name] {
		return "That name is used by RunShore's own databases. Choose another, for example " + in.Name + "-customer."
	}
	for _, db := range existing {
		if db.Name == in.Name {
			return "A customer database called " + in.Name + " already exists."
		}
	}
	if _, ok := dbOwners[normaliseDBOwner(in.Owner)]; !ok {
		return "Owner must be customer or runshore."
	}
	if !dbEnvironments[in.Environment] {
		return "Environment must be production, staging, test or development (or left empty)."
	}
	if !customerDBEngines[in.Engine] {
		return "Only MySQL, PostgreSQL, MongoDB and Sybase ASE can be added."
	}
	if in.Engine == "postgresql" && !customerDBDatabasePattern.MatchString(in.Database) {
		return "Enter the database name (letters, digits, _ $ -; up to 63 characters)."
	}
	if in.Direction != "pull" {
		return "Only \"RunShore connects to it (pull)\" works in this version. Push follows."
	}
	if in.Location != "this" && in.Location != "another" {
		return "Choose This machine or Another machine."
	}
	if in.Location == "another" && !customerDBHostPattern.MatchString(in.Host) {
		return "Enter a valid host name or IP address."
	}
	if in.Port < 1 || in.Port > 65535 {
		return "Enter a port between 1 and 65535."
	}
	if !customerDBUserPattern.MatchString(in.User) {
		return "Enter the monitoring account name."
	}
	if in.Password == "" || len(in.Password) > 200 || strings.ContainsAny(in.Password, "\n\r") {
		return "Enter the monitoring account's password."
	}
	return ""
}

// runCustomerDBScript runs the engine's customer_db.sh. Details go in as
// environment variables; the password stays in its file, which the script reads.
func runCustomerDBScript(root string, rec customerDB, action string) ([]customerDBCheck, string, string, string) {
	script := filepath.Join(root, fmt.Sprintf(customerDBScriptTmpl, rec.Engine))
	if _, err := os.Stat(script); err != nil {
		return nil, "FAIL", "", "script not found: " + fmt.Sprintf(customerDBScriptTmpl, rec.Engine)
	}
	ctx, cancel := context.WithTimeout(context.Background(), customerDBTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, "bash", script, action)
	cmd.Dir = root
	cmd.Env = append(os.Environ(),
		"CDB_NAME="+rec.Name,
		"CDB_CUSTOMER="+rec.Customer,
		"CDB_LOCATION="+rec.Location,
		"CDB_HOST="+rec.Host,
		"CDB_PORT="+strconv.Itoa(rec.Port),
		"CDB_USER="+rec.User,
		"CDB_DATABASE="+rec.Database,
		"CDB_OWNER="+normaliseDBOwner(rec.Owner),
		"CDB_SECRET_FILE="+customerDBSecretPath(root, rec.Name),
	)
	cmd.WaitDelay = time.Second
	out, _ := cmd.CombinedOutput()
	if ctx.Err() == context.DeadlineExceeded {
		return []customerDBCheck{{Status: "FAIL", Text: fmt.Sprintf("no answer within %s", customerDBTimeout)}}, "FAIL", "", string(out)
	}
	checks, result, address := parseCustomerDBOutput(string(out))
	return checks, result, address, string(out)
}

// parseCustomerDBOutput reads the script protocol:
//
//	CHECK PASS|WARN|FAIL <text>
//	ADDRESS <host:port>
//	RESULT=OK|FAIL
func parseCustomerDBOutput(out string) ([]customerDBCheck, string, string) {
	checks := []customerDBCheck{}
	result, address := "FAIL", ""
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		switch {
		case strings.HasPrefix(line, "CHECK "):
			parts := strings.SplitN(strings.TrimPrefix(line, "CHECK "), " ", 2)
			if len(parts) == 2 && (parts[0] == "PASS" || parts[0] == "WARN" || parts[0] == "FAIL") {
				checks = append(checks, customerDBCheck{Status: parts[0], Text: parts[1]})
			}
		case strings.HasPrefix(line, "ADDRESS "):
			address = strings.TrimSpace(strings.TrimPrefix(line, "ADDRESS "))
		case strings.HasPrefix(line, "RESULT="):
			result = strings.TrimSpace(strings.TrimPrefix(line, "RESULT="))
		}
	}
	for _, ch := range checks {
		if ch.Status == "FAIL" {
			result = "FAIL"
		}
	}
	return checks, result, address
}

func customerDBLastLines(s string, n int) string {
	lines := strings.Split(strings.TrimSpace(s), "\n")
	if len(lines) > n {
		lines = lines[len(lines)-n:]
	}
	return strings.Join(lines, " / ")
}

func actionLabel(action string) string {
	switch action {
	case "test":
		return "Test"
	case "register":
		return "Register"
	case "unregister":
		return "Unregister"
	case "discover":
		return "Discovery"
	case "activity":
		return "Activity reading"
	case "assess":
		return "Assessment"
	case "monitor":
		return "Monitoring check"
	}
	return action
}

// customerDBDiscovery is what Discover saves and returns: the inventory read by
// the engine script (server, schemas, largest tables, tables without a primary
// key) and, when the account may read them, the accounts (user@host only).
type customerDBDiscovery struct {
	Name      string            `json:"name"`
	Inventory json.RawMessage   `json:"inventory"`
	Accounts  json.RawMessage   `json:"accounts"`
	Checks    []customerDBCheck `json:"checks"`
}

// parseCustomerDBDiscover takes the DISCOVER_JSON and DISCOVER_ACCOUNTS lines.
// Anything that is not valid JSON is dropped.
func parseCustomerDBDiscover(out string) (json.RawMessage, json.RawMessage) {
	var inv, acc json.RawMessage
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if v, ok := strings.CutPrefix(line, "DISCOVER_JSON "); ok && json.Valid([]byte(v)) {
			inv = json.RawMessage(v)
		}
		if v, ok := strings.CutPrefix(line, "DISCOVER_ACCOUNTS "); ok && json.Valid([]byte(v)) {
			acc = json.RawMessage(v)
		}
	}
	if acc == nil {
		acc = json.RawMessage("null")
	}
	return inv, acc
}

func customerDBDiscoverPath(root, name string) string {
	return filepath.Join(root, customerDBDiscoverDir, name+".json")
}

func saveCustomerDBDiscovery(root string, d customerDBDiscovery) error {
	path := customerDBDiscoverPath(root, d.Name)
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	data, err := json.MarshalIndent(d, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, append(data, '\n'), 0o600)
}

func loadCustomerDBDiscovery(root, name string) (*customerDBDiscovery, error) {
	data, err := os.ReadFile(customerDBDiscoverPath(root, name))
	if err != nil {
		return nil, err
	}
	var d customerDBDiscovery
	if err := json.Unmarshal(data, &d); err != nil {
		return nil, err
	}
	return &d, nil
}

// customerDBActivity is what Activity saves and returns: statement statistics,
// two status readings (for per-second rates), waits and replication, all read
// from performance_schema by the engine script.
type customerDBActivity struct {
	Name     string            `json:"name"`
	Activity json.RawMessage   `json:"activity"`
	Checks   []customerDBCheck `json:"checks"`
}

// parseCustomerDBActivity takes the ACTIVITY_JSON line; invalid JSON is dropped.
func parseCustomerDBActivity(out string) json.RawMessage {
	var act json.RawMessage
	for _, line := range strings.Split(out, "\n") {
		if v, ok := strings.CutPrefix(strings.TrimSpace(line), "ACTIVITY_JSON "); ok && json.Valid([]byte(v)) {
			act = json.RawMessage(v)
		}
	}
	return act
}

func customerDBActivityPath(root, name string) string {
	return filepath.Join(root, customerDBActivityDir, name+".json")
}

func saveCustomerDBActivity(root string, a customerDBActivity) error {
	path := customerDBActivityPath(root, a.Name)
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	data, err := json.MarshalIndent(a, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, append(data, '\n'), 0o600)
}

func loadCustomerDBActivity(root, name string) (*customerDBActivity, error) {
	data, err := os.ReadFile(customerDBActivityPath(root, name))
	if err != nil {
		return nil, err
	}
	var a customerDBActivity
	if err := json.Unmarshal(data, &a); err != nil {
		return nil, err
	}
	return &a, nil
}

// customerDBEdit is what Edit may change. Name, engine and direction stay; an
// empty password keeps the stored one.
type customerDBEdit struct {
	// No Owner field: the owner is set when a database is added and an edit cannot change it.
	Customer    string `json:"customer"`
	Environment string `json:"environment"`
	Location    string `json:"location"`
	Host        string `json:"host"`
	Port        int    `json:"port"`
	Database    string `json:"database"`
	User        string `json:"user"`
	Password    string `json:"password"`
}

// applyCustomerDBEdit returns the updated record and a plain-language problem ("" when fine).
func applyCustomerDBEdit(rec customerDB, e customerDBEdit) (customerDB, string) {
	in := customerDBInput{customerDB: rec, Password: e.Password}
	in.Customer = strings.TrimSpace(e.Customer)
	in.Location = e.Location
	in.Host = strings.TrimSpace(e.Host)
	in.Port = e.Port
	in.User = strings.TrimSpace(e.User)
	in.Database = normaliseCustomerDBDatabase(rec.Engine, e.Database)
	in.Environment = strings.TrimSpace(e.Environment)
	if in.Location == "this" {
		in.Host = ""
	}
	check := in
	if check.Password == "" {
		check.Password = "unchanged" // validate everything else; the stored password is kept
	}
	if problem := validateCustomerDB(check, nil); problem != "" {
		return rec, problem
	}
	out := in.customerDB
	out.LastResult, out.Address = "", ""
	return out, ""
}

// parseCustomerDBJSONLine returns the JSON after the last line starting with
// prefix (for example "MONITOR_JSON "), or nil when there is none or it is invalid.
func parseCustomerDBJSONLine(out, prefix string) json.RawMessage {
	var found json.RawMessage
	for _, line := range strings.Split(out, "\n") {
		if v, ok := strings.CutPrefix(strings.TrimSpace(line), prefix); ok && json.Valid([]byte(v)) {
			found = json.RawMessage(v)
		}
	}
	return found
}
RS_EOF_4
cat > "$WORK/5" <<'RS_EOF_5'
package routes

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCustomerDBStoreValidateSecretAndScript(t *testing.T) {
	root := t.TempDir()
	good := customerDBInput{
		customerDB: customerDB{Customer: "acme", Name: "acme-wordpress", Engine: "mysql", Direction: "pull",
			Location: "another", Host: "192.0.2.10", Port: 3307, User: "runshore_monitor"},
		Password: "s3cret-Value!",
	}
	if p := validateCustomerDB(good, nil); p != "" {
		t.Fatalf("good input refused: %s", p)
	}
	bad := map[string]func(*customerDBInput){
		"reserved":   func(i *customerDBInput) { i.Name = "mysql" },
		"caps":       func(i *customerDBInput) { i.Name = "Acme WordPress" },
		"engine":     func(i *customerDBInput) { i.Engine = "postgresql" },
		"push":       func(i *customerDBInput) { i.Direction = "push" },
		"no host":    func(i *customerDBInput) { i.Host = "" },
		"shell host": func(i *customerDBInput) { i.Host = "a b;rm" },
		"port":       func(i *customerDBInput) { i.Port = 70000 },
		"password":   func(i *customerDBInput) { i.Password = "" },
		"newline":    func(i *customerDBInput) { i.Password = "a\nb" },
	}
	for name, change := range bad {
		in := good
		change(&in)
		if validateCustomerDB(in, nil) == "" {
			t.Errorf("%s: should be refused", name)
		}
	}
	if validateCustomerDB(good, []customerDB{{Name: "acme-wordpress"}}) == "" {
		t.Error("duplicate should be refused")
	}
	this := good
	this.Location, this.Host = "this", ""
	if p := validateCustomerDB(this, nil); p != "" {
		t.Errorf("this machine without host refused: %s", p)
	}

	if err := writeCustomerDBSecret(root, good.Name, good.Password); err != nil {
		t.Fatal(err)
	}
	info, _ := os.Stat(customerDBSecretPath(root, good.Name))
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("secret mode %v", info.Mode().Perm())
	}
	if err := saveCustomerDBs(root, []customerDB{good.customerDB}); err != nil {
		t.Fatal(err)
	}
	reg, _ := os.ReadFile(filepath.Join(root, customerDBRegistry))
	if strings.Contains(string(reg), "s3cret") || strings.Contains(strings.ToLower(string(reg)), "password") {
		t.Fatal("registry holds the password")
	}
	list, err := loadCustomerDBs(root)
	if err != nil || len(list) != 1 || list[0].Port != 3307 {
		t.Fatalf("load: %v %+v", err, list)
	}

	script := filepath.Join(root, "observability/pmm/registration/remote/mysql/customer_db.sh")
	_ = os.MkdirAll(filepath.Dir(script), 0o755)
	_ = os.WriteFile(script, []byte(`#!/usr/bin/env bash
[ "$1" = test ] && [ "$CDB_NAME" = acme-wordpress ] && [ "$CDB_PORT" = 3307 ] && grep -q CUSTOMER_DB_PASS_B64= "$CDB_SECRET_FILE" || { echo "RESULT=FAIL"; exit 1; }
echo "CHECK PASS network"; echo "CHECK WARN perf"; echo "ADDRESS 192.0.2.10:3307"; echo "RESULT=OK"
`), 0o755)
	checks, result, addr, _ := runCustomerDBScript(root, good.customerDB, "test")
	if result != "OK" || addr != "192.0.2.10:3307" || len(checks) != 2 {
		t.Fatalf("script run: %v %s %s", checks, result, addr)
	}
	if _, result, _ = parseCustomerDBOutput("CHECK FAIL x\nRESULT=OK"); result != "FAIL" {
		t.Fatal("FAIL check must fail the result")
	}
	if !customerDBActions["test"] || customerDBActions["deploy"] || customerDBActions["workload"] || customerDBActions["destroy"] {
		t.Fatal("OBSERVE action list must be test/register/unregister only")
	}
}

func TestCustomerDBDiscoverParseSaveLoad(t *testing.T) {
	root := t.TempDir()
	out := "noise\nCHECK PASS ok\nDISCOVER_JSON {\"schemas\":[{\"schema\":\"wordpress\"}]}\nDISCOVER_ACCOUNTS [{\"user\":\"app\",\"host\":\"%\"}]\nRESULT=OK\n"
	inv, acc := parseCustomerDBDiscover(out)
	if inv == nil || !strings.Contains(string(inv), "wordpress") || !strings.Contains(string(acc), "app") {
		t.Fatalf("parse: %s %s", inv, acc)
	}
	if inv, _ := parseCustomerDBDiscover("DISCOVER_JSON {broken\n"); inv != nil {
		t.Fatal("invalid JSON must be dropped")
	}
	if _, acc := parseCustomerDBDiscover("DISCOVER_JSON {}\nDISCOVER_ACCOUNTS null\n"); string(acc) != "null" {
		t.Fatalf("accounts null expected, got %s", acc)
	}
	if err := saveCustomerDBDiscovery(root, customerDBDiscovery{Name: "acme-mysql", Inventory: inv, Accounts: acc}); err != nil {
		t.Fatal(err)
	}
	info, _ := os.Stat(customerDBDiscoverPath(root, "acme-mysql"))
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("discovery file mode %v", info.Mode().Perm())
	}
	d, err := loadCustomerDBDiscovery(root, "acme-mysql")
	if err != nil || !strings.Contains(string(d.Inventory), "wordpress") {
		t.Fatalf("load: %v %+v", err, d)
	}
	if !customerDBActions["discover"] {
		t.Fatal("discover must be an allowed OBSERVE action")
	}
}

func TestCustomerDBActivityParseSaveLoad(t *testing.T) {
	root := t.TempDir()
	act := parseCustomerDBActivity("CHECK PASS ok\nACTIVITY_JSON {\"top_by_time\":[{\"digest\":\"SELECT ?\"}],\"replica\":false}\nRESULT=OK\n")
	if act == nil || !strings.Contains(string(act), "SELECT ?") {
		t.Fatalf("parse: %s", act)
	}
	if parseCustomerDBActivity("ACTIVITY_JSON {broken") != nil {
		t.Fatal("invalid JSON must be dropped")
	}
	if err := saveCustomerDBActivity(root, customerDBActivity{Name: "acme-mysql", Activity: act}); err != nil {
		t.Fatal(err)
	}
	if info, _ := os.Stat(customerDBActivityPath(root, "acme-mysql")); info.Mode().Perm() != 0o600 {
		t.Fatalf("activity file mode %v", info.Mode().Perm())
	}
	a, err := loadCustomerDBActivity(root, "acme-mysql")
	if err != nil || !strings.Contains(string(a.Activity), "SELECT ?") {
		t.Fatalf("load: %v", err)
	}
	if !customerDBActions["activity"] || customerDBActions["workload"] {
		t.Fatal("activity (observe) is allowed; workload (generate) is not")
	}
}

func TestCustomerDBSecretFolderMigrationAndEdit(t *testing.T) {
	root := t.TempDir()
	if !strings.HasSuffix(customerDBSecretPath(root, "acme-mysql"), "shared/secrets/runtime/observe/acme-mysql.env") {
		t.Fatalf("secret path %s", customerDBSecretPath(root, "acme-mysql"))
	}
	old := customerDBLegacySecretPath(root, "acme-mysql")
	_ = os.MkdirAll(filepath.Dir(old), 0o700)
	_ = os.WriteFile(old, []byte("CUSTOMER_DB_PASS_B64=eA==\n"), 0o600)
	migrateCustomerDBSecret(root, "acme-mysql")
	if _, err := os.Stat(old); !os.IsNotExist(err) {
		t.Fatal("old password file should have moved")
	}
	if info, err := os.Stat(customerDBSecretPath(root, "acme-mysql")); err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("moved file missing or wrong mode: %v", err)
	}
	rec := customerDB{Customer: "acme", Name: "acme-mysql", Engine: "mysql", Direction: "pull", Location: "another", Host: "192.0.2.10", Port: 3306, User: "runshore_monitor"}
	out, problem := applyCustomerDBEdit(rec, customerDBEdit{Customer: "acme", Location: "another", Host: "192.0.2.10", Port: 3307, User: "runshore_monitor"})
	if problem != "" || out.Port != 3307 || out.Name != "acme-mysql" || out.Engine != "mysql" {
		t.Fatalf("edit with empty password (keep): %q %+v", problem, out)
	}
	if _, problem := applyCustomerDBEdit(rec, customerDBEdit{Customer: "acme", Location: "another", Host: "", Port: 3307, User: "x"}); problem == "" {
		t.Fatal("edit without a host must be refused")
	}
	if _, problem := applyCustomerDBEdit(rec, customerDBEdit{Customer: "acme", Location: "another", Host: "h", Port: 3307, User: "x", Password: "a\nb"}); problem == "" {
		t.Fatal("password with a newline must be refused")
	}
}

func TestCustomerDBMonitorJSONLine(t *testing.T) {
	out := "CHECK PASS x\nMONITOR_JSON {\"registered\":true,\"up\":1}\nRESULT=OK\n"
	if m := parseCustomerDBJSONLine(out, "MONITOR_JSON "); m == nil || !strings.Contains(string(m), `"up":1`) {
		t.Fatalf("monitor line: %s", m)
	}
	if parseCustomerDBJSONLine("MONITOR_JSON {broken", "MONITOR_JSON ") != nil {
		t.Fatal("invalid JSON must be dropped")
	}
	if !customerDBActions["monitor"] || !customerDBActions["assess"] {
		t.Fatal("monitor and assess must be allowed OBSERVE actions")
	}
}

func TestCustomerDBRemoveLeavesNothingBehind(t *testing.T) {
	root := t.TempDir()
	paths := []string{customerDBSecretPath(root, "gone"), customerDBLegacySecretPath(root, "gone"),
		customerDBDiscoverPath(root, "gone"), customerDBActivityPath(root, "gone"), customerDBAssessPath(root, "gone")}
	keep := customerDBDiscoverPath(root, "other")
	for _, p := range append(paths, keep) {
		if err := os.MkdirAll(filepath.Dir(p), 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte("x"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	removeCustomerDBData(root, "gone")
	for _, p := range paths {
		if _, err := os.Stat(p); !os.IsNotExist(err) {
			t.Errorf("left behind: %s", p)
		}
	}
	if _, err := os.Stat(keep); err != nil {
		t.Error("another database's readings must stay")
	}
	removeCustomerDBData(root, "never-existed") // must not panic
}

// ---- runshore2-permissions: owner decides what RunShore may do (db_permissions.go)

func TestDBPermissionsDenyByDefault(t *testing.T) {
	for _, c := range []struct{ owner, action string }{
		{"admin", "discover"}, {"bogus", "test"}, {OwnerCustomer, ""}, {OwnerCustomer, "drop"},
		{OwnerRunShore, "rm"}, {OwnerRunShore, ""}, {"Customer", "discover"},
	} {
		if dbActionAllowed(c.owner, c.action) {
			t.Errorf("owner %q action %q must be refused", c.owner, c.action)
		}
	}
	if dbContext("bogus") != "" || !strings.Contains(dbActionRefusal("bogus", "test"), "unknown owner") {
		t.Error("unknown owner: no context, and a clear refusal")
	}
}

func TestDBPermissionsCustomerNeverChanged(t *testing.T) {
	for _, a := range dbDemoOnlyActions {
		if dbActionAllowed(OwnerCustomer, a) || dbActionAllowed("", a) {
			t.Errorf("customer database (or one with no owner) must refuse %s", a)
		}
	}
	for _, a := range dbReadOnlyActions {
		if !dbActionAllowed(OwnerCustomer, a) {
			t.Errorf("customer database must allow read-only %s", a)
		}
	}
	if dbContext(OwnerCustomer) != "LIVE" || dbContext("") != "LIVE" {
		t.Error("customer databases are LIVE")
	}
	if !strings.Contains(dbActionRefusal(OwnerCustomer, "failover"), "never changes them") {
		t.Error("customer refusal must say RunShore never changes customer databases")
	}
}

func TestDBPermissionsRunShoreOwner(t *testing.T) {
	for _, a := range append(append([]string{}, dbReadOnlyActions...), dbDemoOnlyActions...) {
		if !dbActionAllowed(OwnerRunShore, a) {
			t.Errorf("RunShore database must allow %s", a)
		}
	}
	if dbContext(OwnerRunShore) != "DEMO" {
		t.Error("RunShore databases are DEMO")
	}
}

func TestCustomerDBOwnerDefaultAndValidation(t *testing.T) {
	root := t.TempDir()
	// A registry saved before owners existed: no owner field.
	old := `[{"customer":"acme","name":"acme-mysql","engine":"mysql","direction":"pull","location":"another","host":"192.0.2.10","port":3307,"user":"runshore_monitor","registered":true}]`
	path := filepath.Join(root, customerDBRegistry)
	_ = os.MkdirAll(filepath.Dir(path), 0o700)
	_ = os.WriteFile(path, []byte(old), 0o600)
	list, err := loadCustomerDBs(root)
	if err != nil || len(list) != 1 || list[0].Owner != OwnerCustomer {
		t.Fatalf("old record must load as customer-owned: %+v %v", list, err)
	}
	views := customerDBViews(list)
	if views[0].Context != "LIVE" {
		t.Errorf("context: %q", views[0].Context)
	}
	in := customerDBInput{customerDB: customerDB{Customer: "acme", Name: "acme-pg", Engine: "mysql", Direction: "pull",
		Location: "another", Host: "192.0.2.10", Port: 3307, User: "runshore_monitor"}, Password: "x"}
	for owner, ok := range map[string]bool{"": true, OwnerCustomer: true, OwnerRunShore: true, "admin": false, "CUSTOMER": false} {
		in.Owner = owner
		if (validateCustomerDB(in, nil) == "") != ok {
			t.Errorf("owner %q: valid=%v expected %v", owner, !ok, ok)
		}
	}
	in.Owner = ""
	for env, ok := range map[string]bool{"": true, "production": true, "test": true, "staging": true, "development": true, "prod": false, "live": false} {
		in.Environment = env
		if (validateCustomerDB(in, nil) == "") != ok {
			t.Errorf("environment %q: expected valid=%v", env, ok)
		}
	}
}

func TestCustomerDBEditCannotChangeOwner(t *testing.T) {
	rec := customerDB{Customer: "acme", Name: "acme-mysql", Engine: "mysql", Direction: "pull", Location: "another",
		Host: "192.0.2.10", Port: 3307, User: "runshore_monitor", Owner: OwnerCustomer}
	var e customerDBEdit
	// An edit request that tries to make the customer's database RunShore-owned (so it would allow destroy).
	body := `{"customer":"acme","location":"another","host":"192.0.2.10","port":3307,"user":"runshore_monitor","owner":"runshore","environment":"test"}`
	if err := json.Unmarshal([]byte(body), &e); err != nil {
		t.Fatal(err)
	}
	out, problem := applyCustomerDBEdit(rec, e)
	if problem != "" {
		t.Fatalf("edit refused: %s", problem)
	}
	if out.Owner != OwnerCustomer {
		t.Fatalf("an edit changed the owner to %q", out.Owner)
	}
	if out.Environment != "test" {
		t.Errorf("environment label not saved: %q", out.Environment)
	}
	if dbActionAllowed(out.Owner, "destroy") {
		t.Error("a customer test database must still refuse destroy")
	}
}

func TestCustomerDBPostgreSQLDatabase(t *testing.T) {
	in := customerDBInput{customerDB: customerDB{Customer: "acme", Name: "acme-pg", Engine: "postgresql", Direction: "pull", Location: "another", Host: "192.0.2.11", Port: 5432, User: "runshore_monitor"}, Password: "x"}
	in.Database = normaliseCustomerDBDatabase(in.Engine, "")
	if in.Database != "postgres" {
		t.Fatalf("PostgreSQL without a database name must default to postgres, got %q", in.Database)
	}
	if problem := validateCustomerDB(in, nil); problem != "" {
		t.Fatalf("PostgreSQL must be accepted: %s", problem)
	}
	in.Database = "appdb; DROP"
	if problem := validateCustomerDB(in, nil); problem == "" {
		t.Fatal("a bad database name must be refused")
	}
	if got := normaliseCustomerDBDatabase("mysql", "appdb"); got != "" {
		t.Fatalf("MySQL keeps no database name, got %q", got)
	}
	in.Engine, in.Database = "sybase", ""
	if problem := validateCustomerDB(in, nil); problem != "" {
		t.Fatalf("Sybase ASE must be accepted (runshore-cdb-sybase-v1): %s", problem)
	}
	in.Engine = "oracle"
	if problem := validateCustomerDB(in, nil); problem == "" {
		t.Fatal("an engine RunShore has no adapter for must be refused")
	}
	in.Engine, in.Database = "mongodb", "anything"
	if problem := validateCustomerDB(in, nil); problem != "" {
		t.Fatalf("MongoDB must be accepted (runshore-cdb-mongodb-v1): %s", problem)
	}
	rec := in.customerDB
	rec.Engine, rec.Database = "postgresql", "appdb"
	out, problem := applyCustomerDBEdit(rec, customerDBEdit{Customer: "acme", Location: "another", Host: "192.0.2.11", Port: 5432, User: "runshore_monitor", Database: "salesdb"})
	if problem != "" || out.Database != "salesdb" {
		t.Fatalf("edit must change the database: %q %+v", problem, out)
	}
}
RS_EOF_5
cat > "$WORK/6" <<'RS_EOF_6'
package routes

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"database-assessment-platform/state"

	"github.com/gin-gonic/gin"
)

func cdbServer(t *testing.T) (*gin.Engine, string) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	root := t.TempDir()
	old := customerDBRoot
	customerDBRoot = func() (string, error) { return root, nil }
	oldDemo := demoDatabaseSource
	demoDatabaseSource = func() []state.DemoDatabase { return nil }
	t.Cleanup(func() { customerDBRoot = old; demoDatabaseSource = oldDemo })
	r := gin.New()
	RegisterObserveCustomerDatabases(r)
	return r, root
}

func cdbDo(r *gin.Engine, method, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

const cdbGood = `{"customer":"acme","name":"acme-wordpress","engine":"mysql","direction":"pull","location":"another","host":"192.0.2.10","port":3307,"user":"runshore_monitor","password":"s3cret-Value!"}`

func TestCustomerDBAddListNeverReturnsPassword(t *testing.T) {
	r, root := cdbServer(t)
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood); w.Code != 200 {
		t.Fatalf("add: %d %s", w.Code, w.Body.String())
	}
	w := cdbDo(r, "GET", "/api/v1/observe/customer-databases", "")
	if w.Code != 200 || strings.Contains(w.Body.String(), "s3cret") || strings.Contains(strings.ToLower(w.Body.String()), "password") {
		t.Fatalf("list leaked or failed: %d %s", w.Code, w.Body.String())
	}
	var got struct{ Databases []customerDB }
	_ = json.Unmarshal(w.Body.Bytes(), &got)
	if len(got.Databases) != 1 || got.Databases[0].Port != 3307 || got.Databases[0].Registered {
		t.Fatalf("unexpected list: %+v", got)
	}
	reg, _ := os.ReadFile(filepath.Join(root, customerDBRegistry))
	if bytes.Contains(reg, []byte("s3cret")) {
		t.Fatal("password written to the registry")
	}
	secret := customerDBSecretPath(root, "acme-wordpress")
	info, err := os.Stat(secret)
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("secret file missing or wrong mode: %v %v", err, info)
	}
	data, _ := os.ReadFile(secret)
	if !strings.Contains(string(data), "CUSTOMER_DB_PASS_B64=czNjcmV0LVZhbHVlIQ==") || strings.Contains(string(data), "s3cret") {
		t.Fatalf("secret file content unexpected")
	}
}

func TestCustomerDBValidation(t *testing.T) {
	r, _ := cdbServer(t)
	cases := map[string]string{
		"reserved name":   strings.Replace(cdbGood, `"acme-wordpress"`, `"mysql"`, 1),
		"bad name":        strings.Replace(cdbGood, `"acme-wordpress"`, `"Acme WordPress"`, 1),
		"engine not yet":  strings.Replace(cdbGood, `"engine":"mysql"`, `"engine":"oracle"`, 1),
		"push not yet":    strings.Replace(cdbGood, `"direction":"pull"`, `"direction":"push"`, 1),
		"no host":         strings.Replace(cdbGood, `"192.0.2.10"`, `""`, 1),
		"bad host":        strings.Replace(cdbGood, `"192.0.2.10"`, `"a b;rm"`, 1),
		"bad port":        strings.Replace(cdbGood, `3307`, `70000`, 1),
		"no password":     strings.Replace(cdbGood, `"s3cret-Value!"`, `""`, 1),
		"newline in pass": strings.Replace(cdbGood, `"s3cret-Value!"`, `"a\nb"`, 1),
	}
	for name, body := range cases {
		if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases", body); w.Code != 400 {
			t.Errorf("%s: want 400, got %d %s", name, w.Code, w.Body.String())
		}
	}
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood); w.Code != 200 {
		t.Fatalf("first add: %d", w.Code)
	}
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood); w.Code != 409 {
		t.Fatalf("duplicate: want 409, got %d", w.Code)
	}
}

func TestCustomerDBThisMachineNeedsNoHost(t *testing.T) {
	r, _ := cdbServer(t)
	body := strings.Replace(strings.Replace(cdbGood, `"another"`, `"this"`, 1), `"192.0.2.10"`, `""`, 1)
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases", body); w.Code != 200 {
		t.Fatalf("this machine: %d %s", w.Code, w.Body.String())
	}
}

func TestCustomerDBOnlyReadOnlyActions(t *testing.T) {
	r, _ := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	for _, action := range []string{"deploy", "workload", "destroy", "drop", "run"} {
		if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/"+action, ""); w.Code != 403 {
			t.Errorf("%s: want 403, got %d", action, w.Code)
		}
	}
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/nobody/test", ""); w.Code != 404 {
		t.Errorf("unknown database: want 404, got %d", w.Code)
	}
}

func TestCustomerDBActionUsesScriptAndRemoveRules(t *testing.T) {
	r, root := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	script := filepath.Join(root, "observability/pmm/registration/remote/mysql/customer_db.sh")
	_ = os.MkdirAll(filepath.Dir(script), 0o755)
	// A stand-in script: proves the details arrive as environment variables and the password stays in its file.
	_ = os.WriteFile(script, []byte(`#!/usr/bin/env bash
[ "$CDB_NAME" = acme-wordpress ] && [ "$CDB_PORT" = 3307 ] && grep -q CUSTOMER_DB_PASS_B64= "$CDB_SECRET_FILE" || { echo "RESULT=FAIL"; exit 1; }
echo "CHECK PASS network ok"; echo "ADDRESS 192.0.2.10:3307"; echo "RESULT=OK"
`), 0o755)
	w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/register", "")
	if w.Code != 200 {
		t.Fatalf("register: %d %s", w.Code, w.Body.String())
	}
	if w := cdbDo(r, "DELETE", "/api/v1/observe/customer-databases/acme-wordpress", ""); w.Code != 409 {
		t.Fatalf("remove while registered: want 409, got %d", w.Code)
	}
	cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/unregister", "")
	if w := cdbDo(r, "DELETE", "/api/v1/observe/customer-databases/acme-wordpress", ""); w.Code != 200 {
		t.Fatalf("remove: %d %s", w.Code, w.Body.String())
	}
	if _, err := os.Stat(customerDBSecretPath(root, "acme-wordpress")); !os.IsNotExist(err) {
		t.Fatal("password file left behind after remove")
	}
}

func TestParseCustomerDBOutput(t *testing.T) {
	checks, result, addr := parseCustomerDBOutput("noise\nCHECK PASS a\nCHECK WARN b\nADDRESS 10.0.0.1:3307\nRESULT=OK\n")
	if result != "OK" || addr != "10.0.0.1:3307" || len(checks) != 2 {
		t.Fatalf("got %v %s %s", checks, result, addr)
	}
	if _, result, _ := parseCustomerDBOutput("CHECK FAIL x\nRESULT=OK\n"); result != "FAIL" {
		t.Fatal("a FAIL check must make the result FAIL")
	}
	if _, result, _ := parseCustomerDBOutput("garbage"); result != "FAIL" {
		t.Fatal("no RESULT line must be FAIL")
	}
}

func TestCustomerDBDiscoverEndpoint(t *testing.T) {
	r, root := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	if w := cdbDo(r, "GET", "/api/v1/observe/customer-databases/acme-wordpress/discover", ""); w.Code != 404 {
		t.Fatalf("before discovery: want 404, got %d", w.Code)
	}
	script := filepath.Join(root, "observability/pmm/registration/remote/mysql/customer_db.sh")
	_ = os.MkdirAll(filepath.Dir(script), 0o755)
	_ = os.WriteFile(script, []byte(`#!/usr/bin/env bash
[ "$1" = discover ] || { echo "RESULT=FAIL"; exit 1; }
echo "CHECK PASS read"
echo 'DISCOVER_JSON {"schemas":[{"schema":"wordpress","tables":12}]}'
echo 'DISCOVER_ACCOUNTS null'
echo "RESULT=OK"
`), 0o755)
	w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/discover", "")
	if w.Code != 200 || !strings.Contains(w.Body.String(), "wordpress") {
		t.Fatalf("discover: %d %s", w.Code, w.Body.String())
	}
	w = cdbDo(r, "GET", "/api/v1/observe/customer-databases/acme-wordpress/discover", "")
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"tables":12`) {
		t.Fatalf("saved discovery: %d %s", w.Code, w.Body.String())
	}
	var list struct{ Databases []customerDB }
	_ = json.Unmarshal(cdbDo(r, "GET", "/api/v1/observe/customer-databases", "").Body.Bytes(), &list)
	if len(list.Databases) != 1 || list.Databases[0].Registered {
		t.Fatal("discover must not change the registration state")
	}
}

func TestCustomerDBActivityEndpoint(t *testing.T) {
	r, root := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	if w := cdbDo(r, "GET", "/api/v1/observe/customer-databases/acme-wordpress/activity", ""); w.Code != 404 {
		t.Fatalf("before a reading: want 404, got %d", w.Code)
	}
	script := filepath.Join(root, "observability/pmm/registration/remote/mysql/customer_db.sh")
	_ = os.MkdirAll(filepath.Dir(script), 0o755)
	_ = os.WriteFile(script, []byte(`#!/usr/bin/env bash
[ "$1" = activity ] || { echo "RESULT=FAIL"; exit 1; }
echo "CHECK PASS read"
echo 'ACTIVITY_JSON {"top_by_time":[{"digest":"SELECT * FROM wp_options WHERE option_name = ?","count":120}],"replica":false}'
echo "RESULT=OK"
`), 0o755)
	w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/activity", "")
	if w.Code != 200 || !strings.Contains(w.Body.String(), "wp_options") {
		t.Fatalf("activity: %d %s", w.Code, w.Body.String())
	}
	w = cdbDo(r, "GET", "/api/v1/observe/customer-databases/acme-wordpress/activity", "")
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"count":120`) {
		t.Fatalf("saved activity: %d %s", w.Code, w.Body.String())
	}
}

func TestCustomerDBEditEndpoint(t *testing.T) {
	r, root := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", strings.Replace(cdbGood, "3307", "3306", 1))
	w := cdbDo(r, "PUT", "/api/v1/observe/customer-databases/acme-wordpress", `{"customer":"acme","location":"another","host":"192.0.2.10","port":3307,"user":"runshore_monitor","password":""}`)
	if w.Code != 200 {
		t.Fatalf("edit: %d %s", w.Code, w.Body.String())
	}
	var list struct{ Databases []customerDB }
	_ = json.Unmarshal(cdbDo(r, "GET", "/api/v1/observe/customer-databases", "").Body.Bytes(), &list)
	if len(list.Databases) != 1 || list.Databases[0].Port != 3307 {
		t.Fatalf("port not changed: %+v", list.Databases)
	}
	data, _ := os.ReadFile(customerDBSecretPath(root, "acme-wordpress"))
	if !strings.Contains(string(data), "CUSTOMER_DB_PASS_B64=czNjcmV0LVZhbHVlIQ==") {
		t.Fatal("empty password must keep the stored one")
	}
	cdbDo(r, "PUT", "/api/v1/observe/customer-databases/acme-wordpress", `{"customer":"acme","location":"another","host":"192.0.2.10","port":3307,"user":"runshore_monitor","password":"new-pass"}`)
	data, _ = os.ReadFile(customerDBSecretPath(root, "acme-wordpress"))
	if !strings.Contains(string(data), "CUSTOMER_DB_PASS_B64=bmV3LXBhc3M=") {
		t.Fatal("new password not stored")
	}
	if w := cdbDo(r, "PUT", "/api/v1/observe/customer-databases/nobody", `{"port":1}`); w.Code != 404 {
		t.Fatalf("unknown: want 404, got %d", w.Code)
	}
	list.Databases[0].Registered = true
	_ = saveCustomerDBs(root, list.Databases)
	if w := cdbDo(r, "PUT", "/api/v1/observe/customer-databases/acme-wordpress", `{"customer":"acme","location":"another","host":"h","port":3307,"user":"u"}`); w.Code != 409 {
		t.Fatalf("edit while registered: want 409, got %d", w.Code)
	}
}

func TestCustomerDBAssessEndpoint(t *testing.T) {
	r, root := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	if w := cdbDo(r, "GET", "/api/v1/observe/customer-databases/acme-wordpress/assess", ""); w.Code != 404 {
		t.Fatalf("before an assessment: want 404, got %d", w.Code)
	}
	script := filepath.Join(root, "observability/pmm/registration/remote/mysql/customer_db.sh")
	_ = os.MkdirAll(filepath.Dir(script), 0o755)
	_ = os.WriteFile(script, []byte(`#!/usr/bin/env bash
echo "CHECK PASS read"
case "$1" in
  discover) echo 'DISCOVER_JSON {"server":{"version":"8.0.46","settings":{"performance_schema":1,"log_bin":0,"slow_query_log":1,"max_connections":151,"innodb_buffer_pool_size_mb":128}},"schemas":[{"schema":"wordpress","tables":12,"data_mb":1,"index_mb":1}],"largest_tables":[],"tables_without_primary_key":[]}'; echo 'DISCOVER_ACCOUNTS null';;
  activity) echo 'ACTIVITY_JSON {"collected_at":"2026-11-25T15:00:06Z","statistics_since":"2026-11-25 13:24:55","status_before":{},"status_after":{},"top_by_time":[],"top_by_count":[],"waits":[],"replica":false}';;
  *) echo "RESULT=FAIL"; exit 1;;
esac
echo "RESULT=OK"
`), 0o755)
	w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/assess", "")
	if w.Code != 200 || !strings.Contains(w.Body.String(), "binlog-off") || !strings.Contains(w.Body.String(), "version-eol") {
		t.Fatalf("assess: %d %s", w.Code, w.Body.String())
	}
	if w := cdbDo(r, "GET", "/api/v1/observe/customer-databases/acme-wordpress/assess", ""); w.Code != 200 || !strings.Contains(w.Body.String(), `"status":"red"`) {
		t.Fatalf("saved assessment: %d %s", w.Code, w.Body.String())
	}
	if w := cdbDo(r, "GET", "/api/v1/observe/customer-databases/acme-wordpress/discover", ""); w.Code != 200 {
		t.Fatal("assess must also save the fresh discovery")
	}
}

func TestCustomerDBMonitorEndpoint(t *testing.T) {
	r, root := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	script := filepath.Join(root, "observability/pmm/registration/remote/mysql/customer_db.sh")
	_ = os.MkdirAll(filepath.Dir(script), 0o755)
	_ = os.WriteFile(script, []byte(`#!/usr/bin/env bash
[ "$1" = monitor ] || { echo "RESULT=FAIL"; exit 1; }
echo "CHECK PASS registered"
echo 'MONITOR_JSON {"registered":true,"agents":[{"type":"mysqld_exporter","status":"Running"}],"all_running":true,"up":1,"last_sample":1795620000}'
echo "RESULT=OK"
`), 0o755)
	w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/monitor", "")
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"mysqld_exporter"`) || !strings.Contains(w.Body.String(), `"last_sample":1795620000`) {
		t.Fatalf("monitor: %d %s", w.Code, w.Body.String())
	}
}

// ---- runshore2-permissions (HTTP)

func TestCustomerDBListShowsOwnerAndContext(t *testing.T) {
	r, _ := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	w := cdbDo(r, "GET", "/api/v1/observe/customer-databases", "")
	var out struct {
		Databases []struct{ Owner, Context, Name string } `json:"databases"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil || len(out.Databases) != 1 {
		t.Fatalf("list: %d %s", w.Code, w.Body.String())
	}
	if out.Databases[0].Owner != OwnerCustomer || out.Databases[0].Context != "LIVE" {
		t.Errorf("new database must be customer-owned and LIVE: %+v", out.Databases[0])
	}
}

func TestCustomerDBActionRefusedForUnknownOwner(t *testing.T) {
	r, root := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	list, _ := loadCustomerDBs(root)
	list[0].Owner = "bogus" // a damaged or hand-edited record
	_ = saveCustomerDBs(root, list)
	w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/discover", "")
	if w.Code != 403 || !strings.Contains(w.Body.String(), "unknown owner") {
		t.Fatalf("unknown owner must refuse every action: %d %s", w.Code, w.Body.String())
	}
}

func TestCustomerDBEditEndpointKeepsOwner(t *testing.T) {
	r, root := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	w := cdbDo(r, "PUT", "/api/v1/observe/customer-databases/acme-wordpress", `{"customer":"acme","location":"another","host":"192.0.2.10","port":3307,"user":"runshore_monitor","owner":"runshore"}`)
	if w.Code != 200 {
		t.Fatalf("edit: %d %s", w.Code, w.Body.String())
	}
	list, _ := loadCustomerDBs(root)
	if list[0].Owner != OwnerCustomer {
		t.Fatalf("PUT changed the owner to %q", list[0].Owner)
	}
}

func TestDemoDatabasesListedAsDemo(t *testing.T) {
	r, _ := cdbServer(t)
	demoDatabaseSource = func() []state.DemoDatabase {
		return []state.DemoDatabase{{Engine: "postgresql", Status: "running", Where: "kubernetes", Location: "postgres"}}
	}
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	w := cdbDo(r, "GET", "/api/v1/observe/customer-databases", "")
	var out struct {
		Databases []struct {
			Name, Owner, Context, Status, Where, Engine string
			Deployed                                    bool
		} `json:"databases"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil || len(out.Databases) != 2 {
		t.Fatalf("want the customer database and the demo one: %d %s", w.Code, w.Body.String())
	}
	d := out.Databases[1]
	if d.Name != "demo-postgresql" || d.Owner != OwnerRunShore || d.Context != "DEMO" || !d.Deployed || d.Status != "running" || d.Where != "kubernetes" || d.Engine != "postgresql" {
		t.Errorf("demo row: %+v", d)
	}
	if out.Databases[0].Context != "LIVE" {
		t.Errorf("customer row must stay LIVE: %+v", out.Databases[0])
	}
}

func TestDemoDatabaseActionsExplained(t *testing.T) {
	r, _ := cdbServer(t)
	w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/demo-postgresql/assess", "")
	if w.Code != 409 || !strings.Contains(w.Body.String(), "demo database") {
		t.Fatalf("demo database action must explain, not 404: %d %s", w.Code, w.Body.String())
	}
}
RS_EOF_6
cat > "$WORK/7" <<'RS_EOF_7'
// dbplat-observe-connect: OBSERVE > Connect, and OBSERVE ADMIN.
// runshore-registration-v1: observability registration is the common Registration panel
// (../shared/ObsRegistration.jsx): one database, many tools, chosen by the user.
// Lists customer databases and adds new ones. Registration always starts here,
// in both directions:
//   pull -- RunShore connects out to the customer database (host, port, account).
//   push -- the customer's host sends to RunShore (an agent pack is generated).
// The monitoring account must not be able to change data; the backend refuses
// accounts with data-changing or admin rights at Test connection.
import { useCallback, useEffect, useRef, useState } from "react";
import {
  ObserveNotAvailable,
  addCustomerDatabase,
  editCustomerDatabase,
  listCustomerDatabases,
  registerCustomerDatabase,
  removeCustomerDatabase,
  testCustomerDatabase,
  unregisterCustomerDatabase,
  getRegistrationStatus,
} from "./observeApi";
import { isLive, readAppMode } from "./observeMode";
import ContextBadge from "./ContextBadge";
import { RegistrationCell, RegistrationDrawer } from "../shared/ObsRegistration";
import { OBS_TOOLS } from "../shared/obsTools";
import useCollapsed from "../shared/useCollapsed";
import CollapsibleSection from "../shared/CollapsibleSection";
import { TWO_COLUMNS } from "../shared/layout";

const ENGINES = [
  { id: "mysql", label: "MySQL", port: 3306, short: "mysql" },
  { id: "postgresql", label: "PostgreSQL", port: 5432, short: "pg" },
  { id: "mongodb", label: "MongoDB", port: 27017, short: "mongo" },
  { id: "sybase", label: "Sybase ASE", port: 5000, short: "ase" },
];

// Use the existing registration matrix: PMM supports MySQL, PostgreSQL and
// MongoDB; New Relic and Splunk also support SAP ASE.
const DEMO_COLLECTORS = OBS_TOOLS; // one list for every workspace (runshore-registration-v1)
const isDemoRow = (db) => Boolean(db?.deployed)
  || String(db?.context || "").toUpperCase() === "DEMO"
  || (String(db?.owner || "").toLowerCase() === "runshore" && /^demo-(mysql|postgresql|mongodb|sybase)$/.test(String(db?.name || "")));

// Saved RunShore DEMO MySQL/PostgreSQL records use the existing OBSERVE
// customer_db.sh registration path (the proven MySQL template). Synthetic
// deployed rows and other engines/tools use the shared REGISTRATION pipeline.
const usesSavedObservePMM = (db) => {
  const engine = String(db?.engine || "").toLowerCase();
  return !db?.deployed
    && String(db?.context || "").toUpperCase() === "DEMO"
    && String(db?.owner || "").toLowerCase() === "runshore"
    && ["mysql", "postgresql"].includes(engine)
    && String(db?.name || "").toLowerCase() === `demo-${engine}`;
};

const demoScope = (db) => {
  const value = String(db?.where || "kubernetes").trim().toLowerCase();
  return ["docker", "kubernetes", "aws", "azure", "gcp"].includes(value) ? value : "kubernetes";
};

// slug turns "Acme WordPress" into "acme-wordpress" (the name rule).
const slug = (text) => text.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+/, "").slice(0, 41);
const suggestName = (customer, engine) => {
  const base = slug(customer).replace(/-+$/, "");
  const short = (ENGINES.find((e) => e.id === engine) || {}).short || engine;
  return base ? `${base}-${short}` : "";
};

const EMPTY_FORM = {
  customer: "",
  name: "",
  engine: "mysql",
  direction: "pull",
  location: "another",
  host: "",
  port: "3306",
  database: "",
  user: "runshore_monitor",
  password: "",
};

const NAME_PATTERN = /^[a-z0-9][a-z0-9-]{1,40}$/;

const btn = {
  height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A",
  background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer",
  fontFamily: "var(--font-sans)",
};
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const btnStop = { ...btn, background: "#383C40", borderColor: "#C66A6A", color: "#F0B1B1" }; // runshore-consistent-demo-v1: stop-type
// While an action runs, only the pressed button pulses and names the action ("Registering...").
// The Status column stays as it is until the action has finished (then the list is reloaded).
const WORKING = { Test: "Testing...", Register: "Registering...", Unregister: "Unregistering...", Remove: "Removing...", Save: "Saving..." };
const PULSE_CSS = "@keyframes rsObservePulse{0%,100%{opacity:1}50%{opacity:.4}}";
const pulse = { animation: "rsObservePulse 1.2s ease-in-out infinite" };
const btnWorking = { ...btn, background: "#1F2A3A", borderColor: "#2E4A66", color: "#79B8FF", cursor: "wait", opacity: 1, ...pulse };
const label = { display: "flex", flexDirection: "column", gap: "5px", fontSize: "12px", color: "#A4AAB3" };
const pill = (tone) => {
  const tones = {
    ok: { background: "#12261E", color: "#56D364", border: "#1F5133" },
    warn: { background: "#2D2410", color: "#E3B341", border: "#5C4813" },
    bad: { background: "#2D1517", color: "#F28B82", border: "#6B2C2F" },
    info: { background: "#1F2A3A", color: "#79B8FF", border: "#2E4A66" },
  };
  const t = tones[tone] || tones.info;
  return { display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "12px", background: t.background, color: t.color, border: `1px solid ${t.border}` };
};

// statusPill: the database's own state. Observability registration has its own column.
function statusPill(db) {
  if (db.deployed) return db.status === "running" ? <span style={pill("ok")}>Running</span> : <span style={pill("warn")}>Stopped</span>;
  if (db.direction === "push" && db.agentPending) return <span style={pill("info")}>Waiting for agent</span>;
  if (db.lastResult === "OK") return <span style={pill("ok")}>Connected</span>;
  if (db.lastResult) return <span style={pill("bad")}>Last check failed</span>;
  return <span style={pill("info")}>Not tested</span>;
}

export default function CustomerDatabasesPanel({ styles, onDemoRegistrationAction, onToolAction, isToolRunning }) {
  const [rows, setRows] = useState([]);
  const [available, setAvailable] = useState(true);
  const [loadError, setLoadError] = useState("");
  const [form, setForm] = useState(EMPTY_FORM);
  // runshore-admin-panel: Customer administration is a normal collapsible panel (collapsed at first).
  const [adminCollapsed, setAdminCollapsed] = useCollapsed("runshore.collapse.customer.administration", true);
  const [formError, setFormError] = useState("");
  const [busy, setBusy] = useState("");
  const [result, setResult] = useState(null);
  const [nameTouched, setNameTouched] = useState(false);
  const [editing, setEditing] = useState("");
  const [refreshing, setRefreshing] = useState(false);
  const [lastUpdated, setLastUpdated] = useState("");
  const [demoRegistrations, setDemoRegistrations] = useState({});
  const [drawer, setDrawer] = useState(null); // database names open in the Registration panel
  const [regBusy, setRegBusy] = useState(false);
  const loadInFlight = useRef(false);
  const live = isLive(readAppMode());
  const [collapsed, setCollapsed] = useCollapsed(live ? "runshore.collapse.customerDatabases" : "runshore.collapse.runshoreDatabases");

  const load = useCallback(async (showRefreshing = false) => {
    if (loadInFlight.current) return;
    loadInFlight.current = true;
    if (showRefreshing) setRefreshing(true);
    try {
      const data = await listCustomerDatabases();
      const nextRows = Array.isArray(data.databases) ? data.databases : [];
      setRows(nextRows);
      setAvailable(true);
      setLoadError("");

      // Read registration state for each deployed DEMO database. Keep the
      // existing OBSERVE record authoritative for PMM on saved MySQL/PostgreSQL
      // DEMO rows; those records use the proven customer_db.sh workflow.
      const demoRows = nextRows.filter(isDemoRow);
      const registrationEntries = await Promise.all(demoRows.map(async (db) => {
        const toolEntries = await Promise.all(DEMO_COLLECTORS.map(async (tool) => {
          if (!tool.engines.includes(db.engine)) {
            return [tool.id, { status: "not_supported", reason: `${tool.label} does not support ${db.engine}.` }];
          }
          if (tool.id === "pmm" && usesSavedObservePMM(db)) {
            return [tool.id, { status: db.registered ? "registered" : "not_registered", reason: "Status follows the existing OBSERVE registration record." }];
          }
          try {
            const status = await getRegistrationStatus(db.engine, tool.id, demoScope(db));
            return [tool.id, { status: status.registered ? "registered" : "not_registered", reason: status.reason || "" }];
          } catch (error) {
            return [tool.id, { status: "unknown", reason: error instanceof Error ? error.message : String(error) }];
          }
        }));
        return [db.name, Object.fromEntries(toolEntries)];
      }));
      setDemoRegistrations(Object.fromEntries(registrationEntries));
      setLastUpdated(new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" }));
    } catch (error) {
      if (error instanceof ObserveNotAvailable) {
        setAvailable(false);
        setLoadError("");
      } else {
        setLoadError(error.message);
      }
    } finally {
      loadInFlight.current = false;
      if (showRefreshing) setRefreshing(false);
    }
  }, []);

  useEffect(() => {
    const initial = window.setTimeout(() => load(true), 0);
    const poller = window.setInterval(() => {
      if (document.visibilityState !== "hidden") load(false);
    }, 15000);
    const onInventoryRefresh = () => load(true);
    const onVisibility = () => {
      if (document.visibilityState === "visible") load(false);
    };
    window.addEventListener("dbplat:databases-refresh", onInventoryRefresh);
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      window.clearTimeout(initial);
      window.clearInterval(poller);
      window.removeEventListener("dbplat:databases-refresh", onInventoryRefresh);
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [load]);

  // The action running on this row ("Test", "Register", ...), or "".
  const busyOn = (name) => Object.keys(WORKING).find((verb) => busy === `${verb} ${name}`) || "";

  const update = (field) => (event) => {
    const raw = event.target.value;
    const value = field === "name" ? slug(raw) : raw;
    if (field === "name") setNameTouched(value !== "");
    setFormError("");
    setForm((current) => {
      const next = { ...current, [field]: value };
      if ((field === "customer" || field === "engine") && !nameTouched) {
        next.name = suggestName(next.customer, next.engine);
      }
      if (field === "engine") {
        const engine = ENGINES.find((e) => e.id === value);
        if (engine) next.port = String(engine.port);
      }
      if (field === "location" && value === "this") next.host = "";
      return next;
    });
  };

  const validate = () => {
    if (!form.customer.trim()) return "Enter the customer name.";
    if (!NAME_PATTERN.test(form.name)) return "Name: 2-41 characters, lower case letters, digits and dashes.";
    const port = Number(form.port);
    if (!Number.isInteger(port) || port < 1 || port > 65535) return "Enter a port between 1 and 65535.";
    if (form.direction === "pull" && form.location === "another" && !form.host.trim()) return "Enter the host name or IP address.";
    if (form.engine === "postgresql" && !form.database.trim()) return "Enter the database the application uses (for example django): RunShore reads its statement statistics there.";
    if (!form.user.trim()) return "Enter the monitoring account.";
    if (!form.password && !editing) return "Enter the monitoring account's password.";
    return "";
  };

  const run = async (label, action) => {
    setBusy(label);
    setResult(null);
    try {
      const data = await action();
      setResult({ ok: true, title: label, lines: data.checks || data.lines || [], message: data.message || "" });
      await load();
    } catch (error) {
      setResult({ ok: false, title: label, lines: error.checks || [], message: error.message });
    } finally {
      setBusy("");
    }
  };

  // statesFor: each observability tool's registration state for one database.
  // Customer databases keep the OBSERVE record (PMM); DEMO databases ask the shared pipeline.
  const statesFor = (db) => {
    if (isDemoRow(db)) return demoRegistrations[db.name] || {};
    return { pmm: { status: db.registered ? "registered" : "not_registered", reason: db.lastChecked ? `Last checked ${db.lastChecked}` : "" } };
  };

  // runshore-tool-guard-v1: is the tool running (true / false / null = unknown on this screen),
  // and is any database on this screen registered with it (then Stop is not offered).
  const toolRunning = (id) => (typeof isToolRunning === "function" ? Boolean(isToolRunning(id)) : null);
  const toolInUse = (id) => rows.some((db) => statesFor(db)?.[id]?.status === "registered");
  const executeToolAction = async (tool, action) => {
    if (typeof onToolAction !== "function") return { ok: false, message: "Starting and stopping tools is not available on this screen." };
    const status = await onToolAction({ tool: tool.id, action });
    if (status === "success") return { ok: true, message: `${tool.label} ${action === "Start" ? "started" : "stopped"}. Full output is in the Activity log.` };
    return { ok: false, message: status === "busy" ? "Another RunShore operation is already running. Wait for it to finish." : `Finished with status ${status || "unknown"}. See the Activity log.` };
  };

  // executeRegistration runs one Test / Register / Unregister for one tool on one database,
  // through the path that workspace already uses, and reports the result to the panel.
  const executeRegistration = async (db, tool, action) => {
    try {
      if (action === "Register" && toolRunning(tool.id) === false) {
        return { ok: false, message: `${tool.label} is not running. Start it first.` };
      }
      const customerRow = !isDemoRow(db);
      if (customerRow && tool.id !== "pmm") {
        return { ok: false, message: `${tool.label} registration for customer databases is not available yet.` };
      }
      if (customerRow || (tool.id === "pmm" && usesSavedObservePMM(db))) {
        const data = action === "Test"
          ? await testCustomerDatabase(db.name)
          : action === "Register"
            ? await registerCustomerDatabase(db.name)
            : await unregisterCustomerDatabase(db.name);
        return { ok: true, lines: data.checks || [], message: data.message || "" };
      }
      if (typeof onDemoRegistrationAction !== "function") {
        return { ok: false, message: "Registration is not connected on this screen. Reload the page; if it persists, report it." };
      }
      const status = await onDemoRegistrationAction({ database: db.engine, tool: tool.id, action });
      if (status !== "success") {
        return { ok: false, message: status === "busy" ? "Another RunShore operation is already running. Wait for it to finish." : `Finished with status ${status || "unknown"}. See the Activity log.` };
      }
      return { ok: true, message: "Full output is in the Activity log." };
    } catch (error) {
      return { ok: false, lines: error?.checks || [], message: error instanceof Error ? error.message : String(error) };
    }
  };

  const drawerDbs = (drawer || []).map((n) => rows.find((r) => r.name === n)).filter(Boolean);

  const save = () => {
    const problem = validate();
    if (problem) {
      setFormError(problem);
      return;
    }
    run("Save", async () => {
      const data = editing
        ? await editCustomerDatabase(editing, { customer: form.customer, location: form.location, host: form.host, port: Number(form.port), database: form.database, user: form.user, password: form.password })
        : await addCustomerDatabase({ ...form, port: Number(form.port) });
      setForm(EMPTY_FORM);
      setNameTouched(false);
      setEditing("");
      return data;
    });
  };

  const startEdit = (db) => {
    setAdminCollapsed(false);
    setEditing(db.name);
    setNameTouched(true);
    setFormError("");
    setForm({ customer: db.customer, name: db.name, engine: db.engine, direction: db.direction, location: db.location, host: db.host || "", port: String(db.port), database: db.database || "", user: db.user, password: "" });
  };

  const cancelEdit = () => {
    setEditing("");
    setNameTouched(false);
    setFormError("");
    setForm(EMPTY_FORM);
  };

  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};

  // runshore-two-columns: CUSTOMER -- databases | right column: Add database, then registration (Manage).
  const registrationDrawer = drawer && drawerDbs.length > 0 ? (
        <RegistrationDrawer
          key={drawer.join(",")}
          styles={styles}
          dbs={drawerDbs}
          statesFor={statesFor}
          isCustomer={live}
          execute={executeRegistration}
          toolRunning={toolRunning}
          toolInUse={toolInUse}
          onToolAction={executeToolAction}
          onBusy={setRegBusy}
          onDone={() => load(true)}
          onClose={() => setDrawer(null)}
        />
  ) : null;
  return (
    <div className="runshore-observe-connect" style={live
      ? { display: "grid", gridTemplateColumns: TWO_COLUMNS, gap: "16px", alignItems: "start" }
      : { display: "flex", flexDirection: "column", gap: "16px" }}>
      <style>{`.runshore-observe-connect input::placeholder { color: #6B7280; font-style: italic; } ${PULSE_CSS}`}</style>
      <div style={{ display: "flex", flexDirection: "column", gap: "16px", minWidth: 0, gridColumn: 1, gridRow: 1 }}>
      {!available && (
        <div style={{ ...pill("info"), borderRadius: "6px", padding: "10px 12px", lineHeight: 1.6 }}>
          This screen is ready, but this RunShore version cannot store or register customer databases yet.
          That arrives in the next update (pull connections first, for MySQL).
        </div>
      )}
      {loadError && <div style={{ ...pill("bad"), borderRadius: "6px", padding: "10px 12px" }}>{loadError}</div>}

      <section style={panel}>
        {/* runshore-centre: title | Collapse in the centre | Last updated + Refresh */}
        <div style={{ ...header, display: "grid", gridTemplateColumns: "1fr auto 1fr", alignItems: "center", gap: "10px", height: "auto", minHeight: "42px" }}>
          <div style={{ display: "flex", flexDirection: "column", gap: "2px", minWidth: 0 }}>
            <h3 style={title}>{live ? "Customer databases" : "RunShore databases"}</h3>
            <span style={{ color: "#A4AAB3", fontSize: "12px" }}>{live ? "RunShore never changes customer data." : "Deployed by RunShore for the demo. Safe to change."}{collapsed ? ` · ${rows.length} ${rows.length === 1 ? "database" : "databases"} (collapsed)` : ""}</span>
          </div>
          <button type="button" style={btn} aria-expanded={!collapsed} title={collapsed ? "Show this panel" : "Hide this panel to make room"} onClick={() => setCollapsed(!collapsed)}>
            {collapsed ? "Expand ▾" : "Collapse ▴"}
          </button>
          <div style={{ display: "flex", alignItems: "center", justifyContent: "flex-end", gap: "10px", flexWrap: "wrap" }}>
            <span aria-live="polite" style={{ color: "#A4AAB3", fontSize: "11px" }}>Last updated: {lastUpdated || "not yet"}</span>
            <button type="button" aria-label="Refresh database inventory" style={refreshing ? btnWorking : btn} disabled={refreshing} onClick={() => load(true)}>
              {refreshing ? "Refreshing..." : "Refresh"}
            </button>
          </div>
        </div>
        {!collapsed && (<div style={{ overflowX: "auto" }}>
          <table style={{ width: "100%", minWidth: 0, borderCollapse: "collapse", fontSize: "12px", textAlign: "center" }}>
            <thead>
              <tr style={{ color: "#A4AAB3", textAlign: "center" }}>
                {[...(live ? [] : ["Owner"]), "Customer", "Name", "Engine", "Direction", "Address", "Status", "Observability", "Last checked", "Actions"].map((h) => (
                  <th key={h} style={{ padding: "8px", fontWeight: 500 }}>{h}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {rows.length === 0 && (
                <tr>
                  <td colSpan={live ? 9 : 10} style={{ padding: "14px 8px", color: "#A4AAB3", borderTop: "1px solid #313742" }}>
                    {live ? "No customer databases yet. Add one with Add database on the right." : "No demo databases yet. Deploy one with the Platform buttons above."}
                  </td>
                </tr>
              )}
              {rows.map((db) => (
                <tr key={db.name} style={{ borderTop: "1px solid #313742", background: drawer && drawer.includes(db.name) ? "#1B2433" : "transparent" }}>
                  {!live && <td style={{ padding: "9px 8px" }}><ContextBadge db={db} /></td>}
                  <td style={{ padding: "9px 8px" }}>{db.customer}</td>
                  <td style={{ padding: "9px 8px" }}>{db.name}</td>
                  <td style={{ padding: "9px 8px" }}>{((ENGINES.find((e) => e.id === db.engine) || {}).label || db.engine).replace(" (coming)", "")}</td>
                  <td style={{ padding: "9px 8px" }}>{db.deployed ? "RunShore deployed" : db.direction === "push" ? "Customer sends" : "RunShore connects"}</td>
                  <td style={{ padding: "9px 8px", fontFamily: "var(--font-mono, monospace)" }}>
                    {db.deployed
                      ? `${db.where === "docker" ? "Docker" : "Kubernetes"} · ${db.host}`
                      : `${db.location === "this" ? `This machine${db.address ? ` (${db.address.split(":")[0]})` : ""}` : db.host}:${db.port}`}
                  </td>
                  <td style={{ padding: "9px 8px" }}>{statusPill(db)}</td>
                  <td style={{ padding: "6px 8px" }}>
                    <RegistrationCell db={db} states={statesFor(db)} toolRunning={toolRunning} isCustomer={!isDemoRow(db)} disabled={regBusy || Boolean(busy)} onOpen={() => setDrawer([db.name])} />
                  </td>
                  <td style={{ padding: "9px 8px", color: "#A4AAB3" }}>{db.lastChecked || "-"}</td>
                  <td style={{ padding: "9px 8px" }}>
                    {isDemoRow(db) ? (
                      <span style={{ color: "#A4AAB3" }}>{db.deployed ? "Deploy and destroy below" : "-"}</span>
                    ) : (
                    <div style={{ display: "flex", gap: "6px", flexWrap: "wrap", justifyContent: "center" }}>
                      <button type="button" title="Test the connection and the monitoring account (read only)" style={busyOn(db.name) === "Test" ? btnWorking : btn} disabled={Boolean(busy) || regBusy} onClick={() => run(`Test ${db.name}`, () => testCustomerDatabase(db.name))}>{busyOn(db.name) === "Test" ? WORKING.Test : "Test connection"}</button>
                      {!db.registered && (
                        <button type="button" style={btn} disabled={Boolean(busy) || regBusy} onClick={() => startEdit(db)}>Edit</button>
                      )}
                      {!db.registered && (
                        <button type="button" style={busyOn(db.name) === "Remove" ? btnWorking : btnStop} disabled={Boolean(busy) || regBusy} onClick={() => run(`Remove ${db.name}`, () => removeCustomerDatabase(db.name))}>{busyOn(db.name) === "Remove" ? WORKING.Remove : "Remove"}</button>
                      )}
                    </div>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>)}
      </section>

      {!live && registrationDrawer}

      {result && (
        <section style={{ ...panel, padding: "10px 12px", fontFamily: "var(--font-mono, monospace)", fontSize: "12px", lineHeight: 1.9 }}>
          {/* runshore-result-clear: the result box can be dismissed */}
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: "10px", fontFamily: "var(--font-sans)" }}>
            <span style={{ color: result.ok ? "#56D364" : "#F28B82" }}>{result.title}: {result.ok ? "done" : "failed"}</span>
            <button type="button" style={btn} title="Clear this result" onClick={() => setResult(null)}>Clear</button>
          </div>
          {result.lines.map((line, i) => (
            <div key={i}>
              <span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}
            </div>
          ))}
          {result.message && <div style={{ color: "#C9CED5", whiteSpace: "pre-wrap" }}>{result.message}</div>}
        </section>
      )}

      </div>
      {live && (
        <div style={{ gridColumn: 2, gridRow: 1, display: "flex", flexDirection: "column", gap: "16px", minWidth: 0 }}>
          {live && (<CollapsibleSection id="customer.administration" collapsed={adminCollapsed} onToggle={() => setAdminCollapsed(!adminCollapsed)} style={{ ...panel, maxHeight: "calc(100svh - 260px)", overflowY: "auto" }}>
              <div style={header}>
                <h3 style={title}>{editing ? `Edit ${editing}` : "Add database"}</h3>
                {editing && <span style={{ color: "#A4AAB3", fontSize: "12px" }}>Name, engine and direction stay the same</span>}
              </div>
              <div style={{ padding: "14px 12px", display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(240px, 1fr))", gap: "12px 16px" }}>
                <label style={label}>Customer<input style={styles?.formSelect} value={form.customer} onChange={update("customer")} placeholder="for example acme" /></label>
                <label style={label}>Name in RunShore<input style={styles?.formSelect} value={form.name} onChange={update("name")} placeholder="filled in from Customer and Engine" disabled={Boolean(editing)} /></label>
                <label style={label}>Engine
                  <select style={styles?.formSelect} value={form.engine} onChange={update("engine")} disabled={Boolean(editing)}>
                    {ENGINES.map((e) => <option key={e.id} value={e.id}>{e.label}</option>)}
                  </select>
                </label>
                <label style={label}>Direction
                  <select style={styles?.formSelect} value={form.direction} onChange={update("direction")} disabled={Boolean(editing)}>
                    <option value="pull">RunShore connects to it (pull)</option>
                    <option value="push">Customer sends to RunShore (push, coming)</option>
                  </select>
                </label>
                {form.direction === "pull" && (
                  <label style={label}>Location
                    <select style={styles?.formSelect} value={form.location} onChange={update("location")}>
                      <option value="this">This machine</option>
                      <option value="another">Another machine</option>
                    </select>
                  </label>
                )}
                {form.direction === "pull" && form.location === "another" && (
                  <label style={label}>Host name or IP address<input style={styles?.formSelect} value={form.host} onChange={update("host")} placeholder="for example 192.0.2.10" /></label>
                )}
                <label style={label}>Port<input style={styles?.formSelect} value={form.port} onChange={update("port")} inputMode="numeric" /></label>
                {form.engine === "postgresql" && (
                  <label style={label}>Database<input style={styles?.formSelect} value={form.database} onChange={update("database")} placeholder="the application's database, for example django" autoComplete="off" /></label>
                )}
                <label style={label}>Monitoring account (cannot change data)<input style={styles?.formSelect} value={form.user} onChange={update("user")} autoComplete="off" /></label>
                <label style={label}>Password<input style={styles?.formSelect} type="password" value={form.password} onChange={update("password")} autoComplete="new-password" placeholder={editing ? "leave empty to keep the current password" : ""} /></label>
              </div>
              <div style={{ padding: "0 12px 14px", color: "#A4AAB3", fontSize: "12px", lineHeight: 1.6 }}>
                {form.direction === "pull" && form.engine === "sybase"
                  ? "RunShore tests the login from this machine (FreeTDS tsql), checks the login has mon_role only (no sa_role, sso_role or oper_role), and reads whether monitoring and SSL are on in ASE. Sybase ASE is monitored by New Relic and Splunk; PMM does not support it."
                  : form.direction === "pull"
                  ? `RunShore tests the connection from inside its cluster over TLS (a database without TLS is refused), checks the account cannot change data, then registers it with PMM (query examples off, so real values are not kept).${form.engine === "postgresql" ? " The account needs LOGIN and pg_monitor only." : form.engine === "mongodb" ? " The account needs Percona's monitoring roles only: pmmMonitor, read on local, clusterMonitor (and directShardOperations on 8.0+)." : form.engine === "mysql" ? " The account needs SELECT, PROCESS, REPLICATION CLIENT and RELOAD only." : ""}`
                  : "RunShore creates a customer agent pack. The customer runs one command on the database host; the agent connects out to RunShore over HTTPS. Their database port is never opened."}
              </div>
              <div style={{ padding: "10px 12px", borderTop: "1px solid #313742", display: "flex", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
                {formError && <span style={{ color: "#F28B82", fontSize: "12px" }}>{formError}</span>}
                <span style={{ flex: 1 }} />
                <button type="button" style={{ ...btn, opacity: 0.6 }} title="Arrives with the backend update" onClick={() => setFormError("Find databases on this host arrives with the backend update.")}>Find databases on this host</button>
                {editing && <button type="button" style={btn} onClick={cancelEdit}>Cancel</button>}
                <button type="button" style={busy === "Save" ? btnWorking : btnMain} disabled={Boolean(busy)} onClick={save}>{busy === "Save" ? "Saving..." : editing ? "Save changes" : "Save"}</button>
              </div>
            </CollapsibleSection>)}
          {registrationDrawer}
        </div>
      )}
    </div>
  );
}
RS_EOF_7

step "1. Check the files"
run cd "$REPO"
ALL_NEW=1; ANY_OTHER=0
for i in $(seq 1 $NF); do
  f="F$i"; o="O$i"; n="N$i"
  [ "$(sha "$WORK/$i")" = "${!n}" ] || { echo "Embedded file $i is damaged. Nothing changed."; exit 1; }
  if [ -e "$REPO/${!f}" ]; then c="$(sha "$REPO/${!f}")"; else c="ABSENT"; fi
  if [ "$c" = "${!n}" ]; then st=new; elif [ "$c" = "${!o}" ]; then st=orig; ALL_NEW=0; else st=OTHER; ANY_OTHER=1; fi
  echo "+ sha256 ${!f} -> $st"
done
[ "$ANY_OTHER" = 0 ] || { echo "A file is not the version I reviewed (changed since). Nothing changed. Send me this output."; exit 1; }

step "2. Install"
if [ "$ALL_NEW" = 1 ]; then echo "Already installed. Re-running the checks only."
else
  run mkdir -p "$BACKUP"
  for i in $(seq 1 $NF); do f="F$i"; [ -e "$REPO/${!f}" ] && run cp -p "$REPO/${!f}" "$BACKUP/$i"; done
  APPLIED=1
  for i in $(seq 1 $NF); do f="F$i"; n="N$i"; if [ -e "$REPO/${!f}" ] && [ "$(sha "$REPO/${!f}")" = "${!n}" ]; then :; else run mkdir -p "$(dirname "$REPO/${!f}")"; run cp "$WORK/$i" "$REPO/${!f}"; case "${!f}" in *.sh) run chmod 755 "$REPO/${!f}";; esac; fi; done
  echo "+ diff (old -> new)"
  for i in $(seq 1 $NF); do f="F$i"; echo "--- ${!f}"; if [ -e "$BACKUP/$i" ]; then diff "$BACKUP/$i" "$REPO/${!f}" | head -40 || true; else echo "  (new file, $(wc -l < "$REPO/${!f}" | tr -d ' ') lines)"; fi; done
fi

step "3. Checks"
for i in $(seq 1 $NF); do f="F$i"; case "${!f}" in *.sh) run bash -n "$REPO/${!f}";; esac; done
( cd "$REPO/ui/backend" && run go vet ./routes/ && run go test -count=1 -run 'Customer|ActionSetsConnectionResult' ./routes/ )
FE_CHANGED=0; for i in $(seq 1 $NF); do f="F$i"; case "${!f}" in ui/frontend/*.js|ui/frontend/*.jsx) FE_CHANGED=1;; esac; done
if [ "$FE_CHANGED" = 1 ]; then ( cd "$REPO/ui/frontend" && run npm run build ); fi
APPLIED=0
echo; echo "RESULT: installed and checked (go vet + go test + npm run build passed)."

step "4. Rebuild and restart RunShore (the backend is a compiled program)"
API="http://127.0.0.1:8080/api/v1/observe/customer-databases"
REBUILT=0
if limactl list 2>/dev/null | grep -q 'runshore-linux.*Running'; then
  echo "  The Linux VM runshore-linux is running and forwards RunShore's ports, so the rebuild would refuse."
  echo "  Stop it first (limactl stop runshore-linux), then run this script again: it skips to here."
elif ask "Rebuild and restart RunShore now (bash scripts/runtime/manage-stack.sh full; RunShore's own processes only)?"; then
  echo "+ bash scripts/runtime/manage-stack.sh full"
  if bash "$REPO/scripts/runtime/manage-stack.sh" full; then REBUILT=1; else echo "  [WARN] the rebuild reported a problem (above)."; fi
  for _ in $(seq 1 60); do curl -s -m 2 -o /dev/null "$API" && break; sleep 2; done
else
  echo "  Not rebuilt. The changes run after: bash scripts/runtime/manage-stack.sh full"
fi

step "5. Customer database spring-sybase (Customer Orders' SAP ASE on the laptop)"
NAME=spring-sybase; CUSTOMER=spring; PORT=5000; LAPTOP=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
L="$REPO/local/machines.env"; [ -f "$L" ] && . "$L"
WUSER="${RS_WIN_USER:-}"; LAN_IP="${RS_LAN_IP:-}"
state() { curl -s -m 10 "$API" 2>/dev/null | python3 -c '
import json,sys
try: d=json.load(sys.stdin)
except Exception: print("down"); sys.exit(0)
for x in (d.get("databases") if isinstance(d,dict) else d) or []:
    if x.get("name")==sys.argv[1]: print("present"); break
else: print("absent")' "$NAME"; }
show() { python3 -c '
import json,sys
raw=sys.stdin.read()
try: d=json.loads(raw)
except Exception: print("  (not JSON) "+raw[:300]); sys.exit(0)
for c in d.get("checks") or []: print("  %-5s %s" % (c.get("status",""), c.get("text","")))
for k in ("message","error"):
    if d.get(k): print("  "+k+": "+str(d[k]))'; }
S="$(state)"; echo "+ curl $API   -> $NAME: $S"
if [ "$S" = down ]; then echo "  RunShore's backend is not answering. Start it, then run this script again."
elif [ -z "$WUSER" ] || ! [[ "$LAN_IP" =~ ^[0-9.]+$ ]]; then echo "  RS_WIN_USER / RS_LAN_IP missing in local/machines.env: add $NAME by hand (Add database)."
else
  if [ "$S" = absent ] && ask "Add $NAME (customer $CUSTOMER, Sybase ASE, $LAN_IP:$PORT, runshore_monitor) to RunShore?"; then
    echo "+ ssh $LAPTOP wsl.exe ... grep -m1 PASSWORD= ~/.runshore-customer/sybase-monitor.env   (read on the laptop, not shown)"
    PW="$(ssh -o ConnectTimeout=10 -o LogLevel=ERROR "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec /usr/bin/grep -m1 PASSWORD= "/home/$WUSER/.runshore-customer/sybase-monitor.env" 2>/dev/null | tr -d '\r' | head -1 || true)"
    PW="${PW#PASSWORD=}"
    if [[ "$PW" =~ ^[A-Za-z0-9]{12,64}$ ]]; then
      BASE="$(printf '{"customer":"%s","name":"%s","engine":"sybase","direction":"pull","location":"another","host":"%s","port":%s,"user":"runshore_monitor","owner":"customer"}' "$CUSTOMER" "$NAME" "$LAN_IP" "$PORT")"
      echo "+ curl -X POST $API  $BASE + password (on stdin, not shown)"
      printf '%s' "$PW" | python3 -c 'import json,sys; d=json.loads(sys.argv[1]); d["password"]=sys.stdin.read(); sys.stdout.write(json.dumps(d))' "$BASE" \
        | curl -sS -m 30 -X POST "$API" -H 'Content-Type: application/json' --data-binary @- | show || true
      PW=""
      S="$(state)"
    else
      PW=""; echo "  The monitoring password could not be read from the laptop (asleep? file missing?). Not added."
    fi
  fi
  if [ "$S" = present ]; then
    echo "+ curl -X POST $API/$NAME/test"
    curl -sS -m 180 -X POST "$API/$NAME/test" -H 'Content-Type: application/json' | show || true
  fi
fi
echo; echo "Then in RunShore: Customer > Databases shows $NAME. Its PMM shows 'PMM does not support Sybase ASE';"
echo "New Relic and Splunk registration for customer databases comes next."
