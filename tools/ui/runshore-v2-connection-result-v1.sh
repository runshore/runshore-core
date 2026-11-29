#!/usr/bin/env bash
# =============================================================================
# runshore-v2-connection-result-v1.sh
# RUN ON: Mac (Terminal), in any folder.
#
# Fix: a Monitor check (or Discover / Activity / Assess / Unregister) no longer overwrites a
# customer database's connection result. Only Test and Register -- the actions that log in -- set it.
# (A failed Monitor check on idurar-mongodb, not yet registered, marked it "Last check failed",
# which then blocked Register: a loop.)
#   ui/backend/routes/observe_customer_databases.go                    (changed)
#   ui/backend/routes/observe_customer_connection_result_test.go       (new test)
# Then: npm run build over tonight's UI layout changes (a check only), and -- if you agree --
# rebuild and restart RunShore so the backend runs the fix (scripts/runtime/manage-stack.sh full;
# stop the Linux VM first if it is running: limactl stop runshore-linux).
# Checks: SHA-256, backup, bash -n, go vet + go test; restored on failure.
# Idempotent. Nothing committed. Output logged and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
NF=2
F1="ui/backend/routes/observe_customer_databases.go"; O1="bbe629b6eff35d30beb2022c1ea04b0eda7db7894b9487fb2f79b76d0bac3485"; N1="655b43ba64caf8abe15988547559379fe2e21f7be9ac96fe501873c5ecfd45ba"
F2="ui/backend/routes/observe_customer_connection_result_test.go"; O2="ABSENT"; N2="83f1685667015c17f1732fb09dc0ccb4c196005cfba49da689620eb9fd7f09d6"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$REPO/logs/backups/connection-result-v1-$TS"
LOGDIR="$REPO/logs/ui-changes"; LOG="$LOGDIR/connection-result-v1-$TS.log"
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
RS_EOF_1
cat > "$WORK/2" <<'RS_EOF_2'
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
RS_EOF_2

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
( cd "$REPO/ui/backend" && run go vet ./routes/ && run go test -count=1 -run 'TestActionSetsConnectionResult|Customer' ./routes/ )
FE_CHANGED=0; for i in $(seq 1 $NF); do f="F$i"; case "${!f}" in ui/frontend/*.js|ui/frontend/*.jsx) FE_CHANGED=1;; esac; done
if [ "$FE_CHANGED" = 1 ]; then ( cd "$REPO/ui/frontend" && run npm run build ); fi
APPLIED=0
echo; echo "RESULT: installed and checked (go vet + go test passed)."

step "4. UI build check (tonight's layout changes; a check only, nothing restored)"
if ( cd "$REPO/ui/frontend" && run npm run build ); then echo "  [OK] UI build passed"; else echo "  [WARN] UI build failed (above) -- send me this output. The backend fix is installed."; fi

step "5. Rebuild and restart RunShore (the backend is a compiled program)"
if limactl list 2>/dev/null | grep -q 'runshore-linux.*Running'; then
  echo "  The Linux VM runshore-linux is running and forwards RunShore's ports, so the rebuild would refuse."
  echo "  Stop it first (limactl stop runshore-linux), then run this script again: it skips to here."
elif ask "Rebuild and restart RunShore now (bash scripts/runtime/manage-stack.sh full; RunShore's own processes only)?"; then
  echo "+ bash scripts/runtime/manage-stack.sh full"
  bash "$REPO/scripts/runtime/manage-stack.sh" full || echo "  [WARN] the rebuild reported a problem (above)."
else
  echo "  Not rebuilt. The fix runs after: bash scripts/runtime/manage-stack.sh full"
fi
echo; echo "Then: Customer > Databases > idurar-mongodb > Test connection, then Manage > tick PMM > Apply."
