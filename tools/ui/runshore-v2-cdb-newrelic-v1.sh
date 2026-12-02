#!/usr/bin/env bash
# =============================================================================
# runshore-v2-cdb-newrelic-v1.sh
# runshore-v2-cdb-newrelic-v1  (runshore-cdb-tools)
# WHERE TO RUN: the Mac (Terminal). Customer databases can be registered with New Relic.
#
# What it installs (all reuse DEMO's New Relic registration, pointed at the customer's host):
#   backend   ?tool=newrelic on test/register/unregister/monitor (no tool = PMM, unchanged);
#             registration kept per tool (record field "tools"); Edit/Remove wait until unregistered
#             from every tool; New Relic register/unregister may take up to 10 minutes
#   adapters  observability/newrelic/registration/remote/<engine>/customer_db.sh + lib/nr_customer.sh
#             mysql       nri-mysql entry  <owner>-<name>-config.yml (REMOTE_MONITORING, TLS, extended InnoDB)
#             postgresql  nri-postgresql entry (TLS, every database)
#             mongodb     mongodb_exporter <owner>-<name>-mongodb-exporter + nri-prometheus (DEMO's settings)
#             sybase      nri-db collector <owner>-<name>-nridb (DEMO's image and 14 MDA queries)
#             Passwords: read from the stored file into Kubernetes on stdin; never on a command line.
#   screen    New Relic enabled for customer MySQL, PostgreSQL, MongoDB and Sybase ASE in the
#             Registration panel; the Observability cell shows New Relic per database.
# Then: rebuild and restart RunShore (asks), and optionally register the four customer databases
# with New Relic through the backend, showing every check (asks).
# Checks: SHA-256, backup, bash -n, go vet + go test; restored on failure.
# Idempotent. Nothing committed. Output logged and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
NF=11
F1="ui/backend/routes/observe_customer_databases.go"; O1="655b43ba64caf8abe15988547559379fe2e21f7be9ac96fe501873c5ecfd45ba"; N1="006ad90a27e90d577978f240eaf865fafa0d16f770695a655255c2c6717cac1d"
F2="ui/backend/routes/observe_customer_databases_store.go"; O2="47f3b2b343ad15b45d7b49a76f0a7d3edbc3f76b99f98e5643d1a544e5aa809b"; N2="80d177943bf1e89e492d4d5ff92a922392a0869c71a6b8a5cc183d3df4923168"
F3="ui/backend/routes/observe_customer_tools_test.go"; O3="ABSENT"; N3="8e9e7ba8284534bb9b44d3ae2d24e2e91db6c4799be9229587f887bf01f527c9"
F4="observability/newrelic/registration/remote/lib/nr_customer.sh"; O4="ABSENT"; N4="b4549e18cb5c47631db7dc7673594bc43d1e2e8b4ad3b44f5fdbd140a89af8de"
F5="observability/newrelic/registration/remote/mysql/customer_db.sh"; O5="ABSENT"; N5="dcc0060bd77ba11c2d043efb0fbb4d90cd83d5642703d45f809a268884086ac5"
F6="observability/newrelic/registration/remote/postgresql/customer_db.sh"; O6="ABSENT"; N6="6101077fb5e6ce01031556f76400033cc04d76b69754a2ebe64864a0358b539e"
F7="observability/newrelic/registration/remote/mongodb/customer_db.sh"; O7="ABSENT"; N7="f21fed1e745a5101988b244c736ccd99eec7524f67fbabbf0513451bc96edb8a"
F8="observability/newrelic/registration/remote/sybase/customer_db.sh"; O8="ABSENT"; N8="ac018f82e662c49455ecac26b3e25047fd306e75fbb18b7e9431e4df9183569c"
F9="ui/frontend/src/components/observe/observeApi.js"; O9="ed25080a6941b4ef116bc1755138d52e07f0c71f6ecc9c9a25e885cd2cd80e91"; N9="1b243e64eabe779fe094efea663fb2ae684deb6523685aa021e707a98bf6d283"
F10="ui/frontend/src/components/shared/obsTools.js"; O10="5d3a0cdf9f9b91380dc2a880c3881bc6dc964ccdca48481090e776f616d3e3f2"; N10="076e264b7723f0bd52a44ba8b803b8a442079365f995810c04b5548e16327020"
F11="ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx"; O11="731eed28ea4059f90fa8e0a87135c714eb45e82f349513512afda2e51d789501"; N11="a88239505a38d566b50faf8644891fc56cbceb96dc61f29863a28e8b12d1096e"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$REPO/logs/backups/cdb-newrelic-v1-$TS"
LOGDIR="$REPO/logs/ui-changes"; LOG="$LOGDIR/cdb-newrelic-v1-$TS.log"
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
	rec.Tools = nil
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
	if registeredAnywhere(list[idx]) { // runshore-cdb-tools: PMM or any other tool
		c.JSON(http.StatusConflict, gin.H{"error": "Unregister " + name + " from every observability tool first."})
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
	// runshore-cdb-tools: ?tool=newrelic etc. (none = PMM, as before)
	tool := c.DefaultQuery("tool", "pmm")
	toolLabel, toolKnown := customerDBTools[tool]
	if !toolKnown {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Registering customer databases with " + tool + " is not built yet."})
		return
	}
	if tool != "pmm" && !customerDBToolActions[action] {
		c.JSON(http.StatusBadRequest, gin.H{"error": toolLabel + " only tests, registers, unregisters and checks monitoring for customer databases."})
		return
	}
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
	checks, result, address, output := runCustomerDBToolScript(root, *rec, action, tool)

	var discovery *customerDBDiscovery
	var activity *customerDBActivity
	var monitor json.RawMessage
	var collectors []collectorStatus
	if action == "monitor" {
		monitor = parseCustomerDBJSONLine(output, "MONITOR_JSON ")
		// One line per observability tool (PMM, New Relic, Splunk, ...) for the Collector box.
		if tool == "pmm" { // runshore-cdb-tools: the collector summary reads PMM's monitor JSON
			collectors = customerDBCollectors(rec.Engine, monitor)
		}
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
			if result == "OK" && (action == "register" || action == "unregister") {
				on := action == "register"
				if tool == "pmm" {
					list[i].Registered = on
				} else if on {
					if list[i].Tools == nil {
						list[i].Tools = map[string]bool{}
					}
					list[i].Tools[tool] = true
				} else {
					delete(list[i].Tools, tool)
					if len(list[i].Tools) == 0 {
						list[i].Tools = nil
					}
				}
			}
		}
		_ = saveCustomerDBs(root, list)
	}

	label := actionLabel(action)
	if tool != "pmm" {
		label += " (" + toolLabel + ")"
	}
	if result != "OK" {
		msg := label + " did not complete."
		if len(checks) == 0 {
			msg = label + " failed: " + customerDBLastLines(output, 3)
		}
		c.JSON(http.StatusUnprocessableEntity, gin.H{"error": msg, "checks": checks, "monitor": monitor, "collectors": collectors})
		return
	}
	c.JSON(http.StatusOK, gin.H{"message": label + " completed for " + name + ".", "checks": checks, "discovery": discovery, "activity": activity, "monitor": monitor, "collectors": collectors})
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
	if registeredAnywhere(list[idx]) { // runshore-cdb-tools: PMM or any other tool
		c.JSON(http.StatusConflict, gin.H{"error": "Unregister " + name + " from every observability tool first, then edit it."})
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
	// Tools: the observability tools other than PMM this database is registered with (runshore-cdb-tools).
	// PMM keeps its own field, Registered, so earlier records and screens read the same.
	Tools map[string]bool `json:"tools,omitempty"`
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

// runshore-cdb-tools: the observability tools a customer database can be registered with. PMM is the
// default (no ?tool=); every other tool has its own adapter, observability/<tool>/registration/remote/<engine>/
// customer_db.sh, with the same contract, and only tests, registers, unregisters and checks monitoring.
var customerDBTools = map[string]string{"pmm": "PMM", "newrelic": "New Relic"}
var customerDBToolActions = map[string]bool{"test": true, "register": true, "unregister": true, "monitor": true}

// customerDBToolTimeout: a tool registration can install a collector (image load, helm upgrade, rollout).
const customerDBToolTimeout = 10 * time.Minute

// registeredAnywhere: registered with PMM or with any other tool (Edit and Remove wait until it is not).
func registeredAnywhere(rec customerDB) bool {
	if rec.Registered {
		return true
	}
	for _, on := range rec.Tools {
		if on {
			return true
		}
	}
	return false
}

// customerDBScriptFor: the adapter for one tool and engine (PMM keeps its original path).
func customerDBScriptFor(tool, engine string) string {
	if tool == "" || tool == "pmm" {
		return fmt.Sprintf(customerDBScriptTmpl, engine)
	}
	return fmt.Sprintf("observability/%s/registration/remote/%s/customer_db.sh", tool, engine)
}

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
	return runCustomerDBToolScript(root, rec, action, "pmm")
}

// runCustomerDBToolScript runs one tool's adapter (runshore-cdb-tools). PMM: runCustomerDBScript.
func runCustomerDBToolScript(root string, rec customerDB, action, tool string) ([]customerDBCheck, string, string, string) {
	rel := customerDBScriptFor(tool, rec.Engine)
	script := filepath.Join(root, rel)
	if _, err := os.Stat(script); err != nil {
		return nil, "FAIL", "", "script not found: " + rel
	}
	timeout := customerDBTimeout
	if tool != "" && tool != "pmm" && (action == "register" || action == "unregister") {
		timeout = customerDBToolTimeout
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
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
		return []customerDBCheck{{Status: "FAIL", Text: fmt.Sprintf("no answer within %s", timeout)}}, "FAIL", "", string(out)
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
RS_EOF_2
cat > "$WORK/3" <<'RS_EOF_3'
package routes

// runshore-cdb-tools: a customer database can be registered with tools other than PMM (?tool=newrelic).
// Each tool has its own adapter and its own registration flag; PMM's behaviour is unchanged.

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

// writeToolScript installs a stand-in adapter that proves which tool's script ran.
func writeToolScript(t *testing.T, root, rel, marker string) {
	t.Helper()
	script := filepath.Join(root, rel)
	_ = os.MkdirAll(filepath.Dir(script), 0o755)
	body := "#!/usr/bin/env bash\n" +
		"[ \"$CDB_NAME\" = acme-wordpress ] && grep -q CUSTOMER_DB_PASS_B64= \"$CDB_SECRET_FILE\" || { echo RESULT=FAIL; exit 1; }\n" +
		"echo \"CHECK PASS " + marker + " $1\"; echo RESULT=OK\n"
	if err := os.WriteFile(script, []byte(body), 0o755); err != nil {
		t.Fatal(err)
	}
}

func cdbRecord(t *testing.T, root, name string) customerDB {
	t.Helper()
	list, err := loadCustomerDBs(root)
	if err != nil {
		t.Fatal(err)
	}
	for _, r := range list {
		if r.Name == name {
			return r
		}
	}
	t.Fatalf("%s not found", name)
	return customerDB{}
}

func TestCustomerDBToolRegistrationIsPerTool(t *testing.T) {
	r, root := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	writeToolScript(t, root, "observability/pmm/registration/remote/mysql/customer_db.sh", "pmm")
	writeToolScript(t, root, "observability/newrelic/registration/remote/mysql/customer_db.sh", "newrelic")

	w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/register?tool=newrelic", "")
	if w.Code != 200 {
		t.Fatalf("register newrelic: %d %s", w.Code, w.Body.String())
	}
	var body struct {
		Message string `json:"message"`
		Checks  []customerDBCheck `json:"checks"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &body)
	if len(body.Checks) == 0 || body.Checks[0].Text != "newrelic register" {
		t.Fatalf("the New Relic adapter did not run: %+v", body.Checks)
	}
	if body.Message != "Register (New Relic) completed for acme-wordpress." {
		t.Fatalf("message: %q", body.Message)
	}
	rec := cdbRecord(t, root, "acme-wordpress")
	if !rec.Tools["newrelic"] || rec.Registered {
		t.Fatalf("want New Relic registered and PMM not: tools=%v registered=%v", rec.Tools, rec.Registered)
	}

	// PMM without ?tool= is unchanged and sets its own flag only.
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/register", ""); w.Code != 200 {
		t.Fatalf("register pmm: %d %s", w.Code, w.Body.String())
	}
	if rec := cdbRecord(t, root, "acme-wordpress"); !rec.Registered || !rec.Tools["newrelic"] {
		t.Fatalf("want both registered: tools=%v registered=%v", rec.Tools, rec.Registered)
	}

	// Remove waits until the database is unregistered from every tool.
	cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/unregister", "")
	if w := cdbDo(r, "DELETE", "/api/v1/observe/customer-databases/acme-wordpress", ""); w.Code != 409 {
		t.Fatalf("remove while New Relic is registered: want 409, got %d", w.Code)
	}
	if w := cdbDo(r, "PUT", "/api/v1/observe/customer-databases/acme-wordpress", `{"customer":"acme","location":"another","host":"192.0.2.11","port":3307,"user":"runshore_monitor"}`); w.Code != 409 {
		t.Fatalf("edit while New Relic is registered: want 409, got %d", w.Code)
	}
	cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/unregister?tool=newrelic", "")
	if rec := cdbRecord(t, root, "acme-wordpress"); rec.Tools != nil || rec.Registered {
		t.Fatalf("want nothing registered: tools=%v registered=%v", rec.Tools, rec.Registered)
	}
	if w := cdbDo(r, "DELETE", "/api/v1/observe/customer-databases/acme-wordpress", ""); w.Code != 200 {
		t.Fatalf("remove: %d %s", w.Code, w.Body.String())
	}
}

func TestCustomerDBToolUnknownOrActionNotAllowed(t *testing.T) {
	r, _ := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/register?tool=splunk", ""); w.Code != 400 {
		t.Fatalf("splunk (not built): want 400, got %d %s", w.Code, w.Body.String())
	}
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/discover?tool=newrelic", ""); w.Code != 400 {
		t.Fatalf("discover with New Relic: want 400, got %d %s", w.Code, w.Body.String())
	}
}

func TestCustomerDBToolScriptMissingFails(t *testing.T) {
	r, _ := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/register?tool=newrelic", "")
	if w.Code != 422 {
		t.Fatalf("no adapter: want 422, got %d %s", w.Code, w.Body.String())
	}
}

func TestCustomerDBScriptForPaths(t *testing.T) {
	if got := customerDBScriptFor("pmm", "mysql"); got != "observability/pmm/registration/remote/mysql/customer_db.sh" {
		t.Fatal(got)
	}
	if got := customerDBScriptFor("newrelic", "sybase"); got != "observability/newrelic/registration/remote/sybase/customer_db.sh" {
		t.Fatal(got)
	}
	if registeredAnywhere(customerDB{}) || !registeredAnywhere(customerDB{Tools: map[string]bool{"newrelic": true}}) {
		t.Fatal("registeredAnywhere")
	}
}
RS_EOF_3
cat > "$WORK/4" <<'RS_EOF_4'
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
  local pod ctr r
  pod="$(K get pods -n "$NR_NS" -l app.kubernetes.io/name=newrelic-infrastructure --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
  [ -n "$pod" ] || pod="$(K get pods -n "$NR_NS" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
  [ -n "$pod" ] || { fail "no running New Relic pod to test the network from"; return; }
  ctr="$(K get pod "$pod" -n "$NR_NS" -o jsonpath='{.spec.containers[0].name}' 2>/dev/null)"
  show "kubectl exec -n $NR_NS $pod -c $ctr -- (bash /dev/tcp or nc) $HOST:$CDB_PORT"
  r="$(K exec -n "$NR_NS" "$pod" -c "$ctr" -- sh -c "if command -v bash >/dev/null 2>&1; then timeout 6 bash -c '</dev/tcp/$HOST/$CDB_PORT' && echo open || echo closed; elif command -v nc >/dev/null 2>&1; then nc -z -w 6 $HOST $CDB_PORT && echo open || echo closed; else echo untested; fi" 2>/dev/null | tail -1)"
  case "$r" in
    open)     pass "Network: New Relic's pods reach $HOST:$CDB_PORT" ;;
    untested) warn "Network: no bash or nc in $pod to test $HOST:$CDB_PORT; the collector will show it" ;;
    *)        fail "Network: New Relic's pods cannot reach $HOST:$CDB_PORT (firewall, port forward or the database is down)" ;;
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
RS_EOF_4
cat > "$WORK/5" <<'RS_EOF_5'
#!/usr/bin/env bash
# observability/newrelic/registration/remote/mysql/customer_db.sh   (runshore-cdb-tools)
# Registers a CUSTOMER MySQL database with New Relic, as DEMO does (kubernetes/mysql/register.sh):
# an nri-mysql entry in New Relic's integrations ConfigMap with REMOTE_MONITORING and the extended
# InnoDB metrics, pointed at the customer's host. Its own entry (<owner>-<name>-config.yml), so DEMO's
# mysql-config.yml and every other customer database are untouched.
# Usage: customer_db.sh test|register|unregister|monitor   (inputs and output: lib/nr_customer.sh)
set -u
ACTION="${1:-}"
case "$ACTION" in test|register|unregister|monitor) ;; *) echo "usage: $0 test|register|unregister|monitor"; echo "RESULT=FAIL"; exit 2;; esac
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
. "$R/observability/newrelic/registration/remote/lib/nr_customer.sh"
nr_inputs

if [ "$ACTION" = monitor ]; then
  if nr_has_integration; then pass "$CDB_NAME has its nri-mysql entry in New Relic ($KEY)"; nr_monitor_json true "nri-mysql"
  else fail "$CDB_NAME is not registered with New Relic"; nr_monitor_json false "nri-mysql"; fi
  finish
fi
nr_check_newrelic
if [ "$ACTION" = unregister ]; then
  nr_remove_integration; nr_restart_agents; nr_state_remove; finish
fi
nr_net_check
[ "$ACTION" = test ] && finish
[ "$FAILS" -eq 0 ] || finish

# register -- the same settings as DEMO, plus TLS (the customer site requires encrypted connections;
# the server certificate is not verified yet, as with PMM).
nr_set_integration "integrations:
  - name: nri-mysql
    env:
      HOSTNAME: ${HOST}
      PORT: ${CDB_PORT}
      USERNAME: ${CDB_USER}
      PASSWORD: @@PASSWORD@@
      ENABLE_TLS: true
      INSECURE_SKIP_VERIFY: true
      REMOTE_MONITORING: true
      EXTENDED_METRICS: true
      EXTENDED_INNODB_METRICS: true
    labels:
      environment: ${OWNER_TAG}
      runshore_customer: ${LABEL_CUSTOMER}
      runshore_database: ${CDB_NAME}
    interval: 15s
"
[ "$FAILS" -eq 0 ] || finish
nr_restart_agents
[ "$FAILS" -eq 0 ] || finish
nr_agent_log_check nri-mysql
nr_state_write mysql
finish
RS_EOF_5
cat > "$WORK/6" <<'RS_EOF_6'
#!/usr/bin/env bash
# observability/newrelic/registration/remote/postgresql/customer_db.sh   (runshore-cdb-tools)
# Registers a CUSTOMER PostgreSQL database with New Relic, as DEMO does (kubernetes/postgres/register.sh):
# an nri-postgresql entry in New Relic's integrations ConfigMap, pointed at the customer's host. Its own
# entry (<owner>-<name>-config.yml), so DEMO's postgres-config.yml is untouched.
# Usage: customer_db.sh test|register|unregister|monitor   (inputs and output: lib/nr_customer.sh)
set -u
ACTION="${1:-}"
case "$ACTION" in test|register|unregister|monitor) ;; *) echo "usage: $0 test|register|unregister|monitor"; echo "RESULT=FAIL"; exit 2;; esac
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
. "$R/observability/newrelic/registration/remote/lib/nr_customer.sh"
nr_inputs
DB="${CDB_DATABASE:-postgres}"
[[ "$DB" =~ ^[A-Za-z0-9_-]{1,63}$ ]] || { fail "invalid database name"; finish; }

if [ "$ACTION" = monitor ]; then
  if nr_has_integration; then pass "$CDB_NAME has its nri-postgresql entry in New Relic ($KEY)"; nr_monitor_json true "nri-postgresql"
  else fail "$CDB_NAME is not registered with New Relic"; nr_monitor_json false "nri-postgresql"; fi
  finish
fi
nr_check_newrelic
if [ "$ACTION" = unregister ]; then
  nr_remove_integration; nr_restart_agents; nr_state_remove; finish
fi
nr_net_check
[ "$ACTION" = test ] && finish
[ "$FAILS" -eq 0 ] || finish

# register -- DEMO's settings, TLS on (certificate not verified yet, as with PMM), every database listed.
nr_set_integration "integrations:
  - name: nri-postgresql
    env:
      HOSTNAME: ${HOST}
      PORT: ${CDB_PORT}
      USERNAME: ${CDB_USER}
      PASSWORD: @@PASSWORD@@
      DATABASE: ${DB}
      ENABLE_SSL: true
      TRUST_SERVER_CERTIFICATE: true
      COLLECTION_LIST: 'ALL'
    labels:
      environment: ${OWNER_TAG}
      runshore_customer: ${LABEL_CUSTOMER}
      runshore_database: ${CDB_NAME}
    interval: 15s
"
[ "$FAILS" -eq 0 ] || finish
nr_restart_agents
[ "$FAILS" -eq 0 ] || finish
nr_agent_log_check nri-postgresql
nr_state_write postgresql
finish
RS_EOF_6
cat > "$WORK/7" <<'RS_EOF_7'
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
  show "helm upgrade --install $NR_RELEASE newrelic/nri-bundle -n $NR_NS --reuse-values -f <DEMO's nri-prometheus settings> --wait --timeout=480s"
  if helm upgrade --install "$NR_RELEASE" newrelic/nri-bundle --namespace "$NR_NS" --reuse-values -f "$VALUES" --wait --timeout=480s >/dev/null 2>&1; then
    pass "nri-prometheus switched on (DEMO's settings); it collects $EXP by its label"
  else
    fail "could not switch on nri-prometheus (helm upgrade failed; is the newrelic helm repo added?)"
  fi
  rm -f "$VALUES"
fi
[ "$FAILS" -eq 0 ] && nr_state_write mongodb
finish
RS_EOF_7
cat > "$WORK/8" <<'RS_EOF_8'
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
show "kubectl rollout restart + status deployment/$DEP --timeout=180s"
K rollout restart "deployment/$DEP" -n "$NR_NS" >/dev/null 2>&1 || true
kubectl rollout status "deployment/$DEP" -n "$NR_NS" --timeout=180s >/dev/null 2>&1 && pass "nri-db collector $DEP is running" || { fail "nri-db collector $DEP did not start within 180 s"; K logs -n "$NR_NS" "deployment/$DEP" --tail=10 2>/dev/null | sed 's/^/    /'; finish; }

# 4. it logs in and reads the MDA tables (first queries run within a minute)
show "sleep 60; kubectl logs deployment/$DEP --since=2m | grep -iE 'exception|error|login failed'"
sleep 60
BAD="$(K logs -n "$NR_NS" "deployment/$DEP" --since=2m 2>/dev/null | grep -iE 'exception|login failed|error' | grep -viE 'error_?count|errors?=0' | tail -4)"
if [ -n "$BAD" ]; then
  fail "nri-db reports errors reading $HOST:$CDB_PORT (last lines below)"
  printf '%s\n' "$BAD" | sed -E 's/(password|PASSWORD)[=:][^ ,]*/\1=***/g; s/^/    /'
else
  pass "nri-db reads $HOST:$CDB_PORT with no errors (events arrive in New Relic within a few minutes)"
fi
[ "$FAILS" -eq 0 ] && nr_state_write sybase
finish
RS_EOF_8
cat > "$WORK/9" <<'RS_EOF_9'
// dbplat-observe-api: client for the OBSERVE (customer database) API.
// Every call goes to /api/v1/observe/... so the backend can enforce the
// BUILD / OBSERVE boundary at one prefix. Passwords are sent once, when a
// database is added, and are never returned by the API.
import { BACKEND_ORIGIN } from "../../services/hosts";
import { dbContext } from "./dbContext";
import { isLive, readAppMode } from "./observeMode";

const BASE = `${BACKEND_ORIGIN}/api/v1/observe/customer-databases`;

export class ObserveNotAvailable extends Error {
  constructor() {
    super("This RunShore version cannot manage customer databases yet.");
    this.name = "ObserveNotAvailable";
  }
}

async function call(path, options = {}) {
  let response;
  try {
    response = await fetch(`${BASE}${path}`, {
      headers: { "Content-Type": "application/json" },
      ...options,
    });
  } catch (error) {
    throw new Error(`The RunShore backend is not answering (${error instanceof Error ? error.message : String(error)}).`, { cause: error });
  }
  let data;
  try {
    data = await response.json();
  } catch {
    data = {};
  }
  // A 404 without a RunShore error message means the API itself is missing (older
  // RunShore). A 404 with one is a normal answer, such as "No reading yet".
  if (response.status === 404 && !data.error) {
    throw new ObserveNotAvailable();
  }
  if (!response.ok) {
    const failure = new Error(data.error || `Request failed (HTTP ${response.status}).`);
    failure.status = response.status;
    failure.checks = Array.isArray(data.checks) ? data.checks : [];
    failure.monitor = data.monitor || null;
    failure.collectors = Array.isArray(data.collectors) ? data.collectors : [];
    throw failure;
  }
  return data;
}

// Read the registration state for one database/tool pair. This is deliberately
// status-only; mutations continue through the shared RunShore execution pipeline.
export async function getRegistrationStatus(database, tool, scope = "kubernetes") {
  const db = String(database || "").trim().toLowerCase();
  const collector = String(tool || "").trim().toLowerCase();
  const requestedScope = String(scope || "kubernetes").trim().toLowerCase();
  const activeScope = ["docker", "kubernetes", "aws", "azure", "gcp"].includes(requestedScope)
    ? requestedScope
    : "kubernetes";
  if (!db || !collector) throw new Error("A database engine and observability tool are required.");

  let response;
  try {
    response = await fetch(
      `${BACKEND_ORIGIN}/api/v1/registration/status/${encodeURIComponent(db)}/${encodeURIComponent(collector)}?scope=${encodeURIComponent(activeScope)}`,
    );
  } catch (error) {
    throw new Error(`The registration status API is not answering (${error instanceof Error ? error.message : String(error)}).`, { cause: error });
  }
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || `Registration status request failed (HTTP ${response.status}).`);
  return data;
}

// listCustomerDatabases returns the databases of the world on screen: LIVE shows the
// customer's, DEMO shows RunShore's. The backend still enforces what each may do.
export const listCustomerDatabases = async () => {
  const data = await call("");
  const want = isLive(readAppMode()) ? "LIVE" : "DEMO";
  return { ...data, databases: (Array.isArray(data.databases) ? data.databases : []).filter((db) => dbContext(db) === want) };
};
export const addCustomerDatabase = (record) => call("", { method: "POST", body: JSON.stringify(record) });
export const editCustomerDatabase = (name, changes) => call(`/${encodeURIComponent(name)}`, { method: "PUT", body: JSON.stringify(changes) });
export const removeCustomerDatabase = (name) => call(`/${encodeURIComponent(name)}`, { method: "DELETE" });
// runshore-cdb-tools: tool = "pmm" (default, no parameter) | "newrelic" ... -- the backend runs that tool's adapter.
const toolQuery = (tool) => (tool && tool !== "pmm" ? `?tool=${encodeURIComponent(tool)}` : "");
export const testCustomerDatabase = (name, tool) => call(`/${encodeURIComponent(name)}/test${toolQuery(tool)}`, { method: "POST" });
export const registerCustomerDatabase = (name, tool) => call(`/${encodeURIComponent(name)}/register${toolQuery(tool)}`, { method: "POST" });
export const unregisterCustomerDatabase = (name, tool) => call(`/${encodeURIComponent(name)}/unregister${toolQuery(tool)}`, { method: "POST" });
export const discoverCustomerDatabase = (name) => call(`/${encodeURIComponent(name)}/discover`, { method: "POST" });
export const getCustomerDatabaseDiscovery = (name) => call(`/${encodeURIComponent(name)}/discover`);
export const readCustomerDatabaseActivity = (name) => call(`/${encodeURIComponent(name)}/activity`, { method: "POST" });
export const getCustomerDatabaseActivity = (name) => call(`/${encodeURIComponent(name)}/activity`);
export const runCustomerDatabaseAssessment = (name) => call(`/${encodeURIComponent(name)}/assess`, { method: "POST" });
export const getCustomerDatabaseAssessment = (name) => call(`/${encodeURIComponent(name)}/assess`);
export const checkCustomerDatabaseMonitoring = (name) => call(`/${encodeURIComponent(name)}/monitor`, { method: "POST" });

// openPMM makes sure RunShore's PMM port forward is up, then opens a PMM page
// (path like "/graph/d/...") in a new tab.
export async function openPMM(path) {
  const tab = window.open("about:blank", "_blank");
  try {
    const response = await fetch(`${BACKEND_ORIGIN}/api/v1/pmm/web-access`, { method: "POST" });
    const data = await response.json().catch(() => ({}));
    const base = String(data.url || "https://127.0.0.1:18443/graph/login").replace(/\/graph\/login$/, "");
    if (tab) tab.location.href = `${base}${path}`;
    return data;
  } catch (error) {
    if (tab) tab.close();
    throw new Error(`PMM could not be opened (${error instanceof Error ? error.message : String(error)}).`, { cause: error });
  }
}
RS_EOF_9
cat > "$WORK/10" <<'RS_EOF_10'
// runshore-registration-v1: observability tools and where each can be registered.
// Shared by the Registration panel and every database table.

// Which engines each tool supports, and whether RunShore can register it against a
// customer database yet (PMM and New Relic have remote adapters; Splunk not yet).
export const OBS_TOOLS = [
  { id: "pmm", label: "PMM", engines: ["mysql", "postgresql", "mongodb"], customer: ["mysql", "postgresql", "mongodb"] },
  { id: "newrelic", label: "New Relic", engines: ["mysql", "postgresql", "mongodb", "sybase"], customer: ["mysql", "postgresql", "mongodb", "sybase"] }, // runshore-cdb-tools
  { id: "splunk", label: "Splunk", engines: ["mysql", "postgresql", "mongodb", "sybase"], customer: [] },
];

// toolAvailability says whether a tool can be used for this database, and why not.
const ENGINE_NAMES = { mysql: "MySQL", postgresql: "PostgreSQL", mongodb: "MongoDB", sybase: "Sybase ASE" };

export function toolAvailability(tool, db, isCustomer) {
  const engine = String(db?.engine || "").toLowerCase();
  // Registration follows what is actually running: a local database must be running,
  // a remote (customer) database must have passed its connection test.
  // runshore-obs-messages: the most basic reason first -- what the tool cannot do at all, then what is
  // not built yet, then the state of this database.
  const name = ENGINE_NAMES[engine] || engine || "this engine";
  if (!tool.engines.includes(engine)) return { ok: false, reason: `${tool.label} does not support ${name}.` };
  if (isCustomer && !tool.customer.includes(engine)) {
    return { ok: false, reason: tool.customer.length
      ? `${tool.label} registration for customer ${name} databases is not built yet.`
      : `${tool.label} registration for customer databases is not built yet.` };
  }
  if (db?.deployed && String(db?.status || "").toLowerCase() !== "running") return { ok: false, reason: "The database is not running. Start it first." };
  if (isCustomer && db?.lastResult && db.lastResult !== "OK") return { ok: false, reason: "The last connection test failed. Run Test connection first." };
  return { ok: true, reason: "" };
}
RS_EOF_10
cat > "$WORK/11" <<'RS_EOF_11'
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
import { CollapseButton, headerToggle } from "../shared/CollapsibleSection"; // runshore-collapse-end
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
  background: "#272C36", color: "#E3E7EC", fontSize: "11px", fontWeight: 500, cursor: "pointer",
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
const label = { display: "flex", flexDirection: "column", gap: "5px", fontSize: "11px", color: "#A4AAB3" };
const pill = (tone) => {
  const tones = {
    ok: { background: "#12261E", color: "#56D364", border: "#1F5133" },
    warn: { background: "#2D2410", color: "#E3B341", border: "#5C4813" },
    bad: { background: "#2D1517", color: "#F28B82", border: "#6B2C2F" },
    info: { background: "#1F2A3A", color: "#79B8FF", border: "#2E4A66" },
  };
  const t = tones[tone] || tones.info;
  return { display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "11px", background: t.background, color: t.color, border: `1px solid ${t.border}` };
};

// statusPill: the database's own state. Observability registration has its own column.
function statusPill(db) {
  if (db.deployed) return db.status === "running" ? <span style={pill("ok")}>Running</span> : <span style={pill("warn")}>Stopped</span>;
  if (db.direction === "push" && db.agentPending) return <span style={pill("info")}>Waiting for agent</span>;
  if (db.lastResult === "OK") return <span style={pill("ok")}>Connected</span>;
  if (db.lastResult) return <span style={pill("bad")}>Last check failed</span>;
  return <span style={pill("info")}>Not tested</span>;
}

export default function CustomerDatabasesPanel({ styles, onDemoRegistrationAction, onToolAction, isToolRunning, headerActions = null }) {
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
    // runshore-cdb-tools: PMM keeps its own flag; other tools are listed in db.tools
    const reason = db.lastChecked ? `Last checked ${db.lastChecked}` : "";
    return {
      pmm: { status: db.registered ? "registered" : "not_registered", reason },
      newrelic: { status: db.tools?.newrelic ? "registered" : "not_registered", reason },
    };
  };

  // runshore-tool-guard-v1: is the tool running (true / false / null = unknown on this screen),
  // and is any database on this screen registered with it (then Stop is not offered).
  const toolRunning = (id) => (typeof isToolRunning === "function" ? Boolean(isToolRunning(id)) : null);
  const toolInUse = (id) => rows.some((db) => statesFor(db)?.[id]?.status === "registered");
  // runshore-obs-left: the Actions column only when some row has actions (customer rows; LIVE always).
  const showActions = live || rows.some((db) => !isDemoRow(db));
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
      if (customerRow && !["pmm", "newrelic"].includes(tool.id)) { // runshore-cdb-tools: PMM and New Relic have adapters
        return { ok: false, message: `${tool.label} registration for customer databases is not available yet.` };
      }
      if (customerRow || (tool.id === "pmm" && usesSavedObservePMM(db))) {
        const data = action === "Test"
          ? await testCustomerDatabase(db.name, tool.id)
          : action === "Register"
            ? await registerCustomerDatabase(db.name, tool.id)
            : await unregisterCustomerDatabase(db.name, tool.id);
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
    <div className={live ? "runshore-observe-connect rs-cols" : "runshore-observe-connect"} style={live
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
        {/* runshore-collapse-end: title | Last updated + Refresh | chevron at the right edge (same as every panel) */}
        <div onClick={headerToggle(() => setCollapsed(!collapsed))} style={{ ...header, display: "grid", gridTemplateColumns: "minmax(0, 1fr) auto auto", alignItems: "center", gap: "10px", height: "42px", boxSizing: "border-box", cursor: "pointer" }}>
          {/* runshore-panel-heights: one line, 42px like every other panel header -- title, then the note cut short with "…" */}
          <div style={{ display: "flex", alignItems: "baseline", gap: "10px", minWidth: 0, whiteSpace: "nowrap" }}>
            <h3 style={{ ...title, flex: "0 0 auto" }}>{live ? "Customer databases" : "RunShore databases"}</h3>
            <span title={live ? "RunShore never changes customer data." : "Deployed by RunShore for the demo. Safe to change."} style={{ color: "#A4AAB3", fontSize: "11px", minWidth: 0, overflow: "hidden", textOverflow: "ellipsis" }}>{live ? "RunShore never changes customer data." : "Deployed by RunShore for the demo. Safe to change."}{collapsed ? ` · ${rows.length} ${rows.length === 1 ? "database" : "databases"}` : ""}</span>
          </div>
          <div style={{ display: "flex", alignItems: "center", justifyContent: "flex-end", gap: "10px", whiteSpace: "nowrap" }}>
            {/* runshore-ops-actions: DEMO puts Operations Console / Workloads / Run Diagnostics here; "Last updated" then moves to Refresh's hover text */}
            {headerActions}
            {!headerActions && <span aria-live="polite" style={{ color: "#A4AAB3", fontSize: "10px" }}>Last updated: {lastUpdated || "not yet"}</span>}
            <button type="button" aria-label="Refresh database inventory" title={`Last updated: ${lastUpdated || "not yet"}`} style={{ ...(refreshing ? btnWorking : btn), height: "26px", padding: "0 10px", boxSizing: "border-box" }} disabled={refreshing} onClick={() => load(true)}>
              {refreshing ? "Refreshing..." : "Refresh"}
            </button>
          </div>
          <CollapseButton collapsed={collapsed} onToggle={() => setCollapsed(!collapsed)} label="the databases table" />
        </div>
        {/* runshore-obs-left: DEMO rows have no row actions (Deploy / Destroy are in the DATABASE panel), so the column only shows when a customer row is listed */}
        {!collapsed && (<div style={{ overflowX: "auto" }}>
          <table style={{ width: "100%", minWidth: 0, borderCollapse: "collapse", fontSize: "11px", textAlign: "center" }}>
            <thead>
              <tr style={{ color: "#A4AAB3", textAlign: "center" }}>
                {[...(live ? [] : ["Owner"]), "Customer", "Name", "Engine", "Direction", "Address", "Status", "Observability", "Last checked", ...(showActions ? ["Actions"] : [])].map((h) => (
                  <th key={h} style={{ padding: "7px 6px", fontWeight: 500, whiteSpace: "nowrap", textAlign: h === "Observability" ? "left" : "center" }}>{h}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {rows.length === 0 && (
                <tr>
                  <td colSpan={(live ? 8 : 9) + (showActions ? 1 : 0)} style={{ padding: "14px 8px", color: "#A4AAB3", borderTop: "1px solid #313742" }}>
                    {live ? "No customer databases yet. Add one with Add database on the right." : "No demo databases yet. Deploy one with the Platform buttons above."}
                  </td>
                </tr>
              )}
              {rows.map((db) => (
                <tr key={db.name} style={{ borderTop: "1px solid #313742", background: drawer && drawer.includes(db.name) ? "#1B2433" : "transparent" }}>
                  {!live && <td style={{ padding: "7px 6px" }}><ContextBadge db={db} /></td>}
                  <td style={{ padding: "7px 6px" }}>{db.customer}</td>
                  <td style={{ padding: "7px 6px" }}>{db.name}</td>
                  <td style={{ padding: "7px 6px" }}>{((ENGINES.find((e) => e.id === db.engine) || {}).label || db.engine).replace(" (coming)", "")}</td>
                  <td style={{ padding: "7px 6px" }}>{db.deployed ? "RunShore deployed" : db.direction === "push" ? "Customer sends" : "RunShore connects"}</td>
                  <td style={{ padding: "7px 6px", fontFamily: "var(--font-mono, monospace)" }}>
                    {db.deployed
                      ? `${db.where === "docker" ? "Docker" : "Kubernetes"} · ${db.host}`
                      : `${db.location === "this" ? `This machine${db.address ? ` (${db.address.split(":")[0]})` : ""}` : db.host}:${db.port}`}
                  </td>
                  <td style={{ padding: "7px 6px" }}>{statusPill(db)}</td>
                  <td style={{ padding: "5px 6px", textAlign: "left" }}>
                    <RegistrationCell db={db} states={statesFor(db)} toolRunning={toolRunning} isCustomer={!isDemoRow(db)} disabled={regBusy || Boolean(busy)} onOpen={() => setDrawer([db.name])} />
                  </td>
                  <td style={{ padding: "7px 6px", color: "#A4AAB3", whiteSpace: "nowrap" }}>{db.lastChecked || "-"}</td>
                  {showActions && <td style={{ padding: "7px 6px" }}>
                    {isDemoRow(db) ? (
                      <span style={{ color: "#A4AAB3" }}>{db.deployed ? "Deploy and destroy below" : "-"}</span>
                    ) : (
                    <div style={{ display: "flex", gap: "6px", flexWrap: "wrap", justifyContent: "center" }}>
                      <button type="button" title="Test the connection and the monitoring account (read only)" style={busyOn(db.name) === "Test" ? btnWorking : btn} disabled={Boolean(busy) || regBusy} onClick={() => run(`Test ${db.name}`, () => testCustomerDatabase(db.name))}>{busyOn(db.name) === "Test" ? WORKING.Test : "Test connection"}</button>
                      {!db.registered && !Object.values(db.tools || {}).some(Boolean) && (
                        <button type="button" style={btn} disabled={Boolean(busy) || regBusy} onClick={() => startEdit(db)}>Edit</button>
                      )}
                      {!db.registered && !Object.values(db.tools || {}).some(Boolean) && (
                        <button type="button" style={busyOn(db.name) === "Remove" ? btnWorking : btnStop} disabled={Boolean(busy) || regBusy} onClick={() => run(`Remove ${db.name}`, () => removeCustomerDatabase(db.name))}>{busyOn(db.name) === "Remove" ? WORKING.Remove : "Remove"}</button>
                      )}
                    </div>
                    )}
                  </td>}
                </tr>
              ))}
            </tbody>
          </table>
        </div>)}
      </section>

      {!live && registrationDrawer}

      {result && (
        <section style={{ ...panel, padding: "10px 12px", fontFamily: "var(--font-mono, monospace)", fontSize: "11px", lineHeight: 1.9 }}>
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
                {editing && <span style={{ color: "#A4AAB3", fontSize: "11px" }}>Name, engine and direction stay the same</span>}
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
              <div style={{ padding: "0 12px 14px", color: "#A4AAB3", fontSize: "11px", lineHeight: 1.6 }}>
                {form.direction === "pull" && form.engine === "sybase"
                  ? "RunShore tests the login from this machine (FreeTDS tsql), checks the login has mon_role only (no sa_role, sso_role or oper_role), and reads whether monitoring and SSL are on in ASE. Sybase ASE is monitored by New Relic and Splunk; PMM does not support it."
                  : form.direction === "pull"
                  ? `RunShore tests the connection from inside its cluster over TLS (a database without TLS is refused), checks the account cannot change data, then registers it with PMM (query examples off, so real values are not kept).${form.engine === "postgresql" ? " The account needs LOGIN and pg_monitor only." : form.engine === "mongodb" ? " The account needs Percona's monitoring roles only: pmmMonitor, read on local, clusterMonitor (and directShardOperations on 8.0+)." : form.engine === "mysql" ? " The account needs SELECT, PROCESS, REPLICATION CLIENT and RELOAD only." : ""}`
                  : "RunShore creates a customer agent pack. The customer runs one command on the database host; the agent connects out to RunShore over HTTPS. Their database port is never opened."}
              </div>
              <div style={{ padding: "10px 12px", borderTop: "1px solid #313742", display: "flex", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
                {formError && <span style={{ color: "#F28B82", fontSize: "11px" }}>{formError}</span>}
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
RS_EOF_11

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

step "5. Register the customer databases with New Relic (optional)"
showres() { python3 -c '
import json,sys
raw=sys.stdin.read()
try: d=json.loads(raw)
except Exception: print("  (not JSON) "+raw[:300]); sys.exit(0)
for c in d.get("checks") or []: print("  %-5s %s" % (c.get("status",""), c.get("text","")))
for k in ("message","error"):
    if d.get(k): print("  "+k+": "+str(d[k]))'; }
# The new backend refuses a tool it has no adapter for; an old one would ignore ?tool= (so it is checked first).
echo "+ curl -X POST $API/wordpress-mysql/test?tool=splunk   (the new backend answers: not built yet)"
PROBE="$(curl -s -m 20 -X POST "$API/wordpress-mysql/test?tool=splunk" 2>/dev/null || true)"
if ! printf '%s' "$PROBE" | grep -q 'not built yet'; then
  echo "  The running backend is not the new one yet (rebuild in step 4 first). Skipping registration."
elif ask "Register wordpress-mysql, django-pg, idurar-mongodb and spring-sybase with New Relic now (1-3 minutes each)?"; then
  for n in wordpress-mysql django-pg idurar-mongodb spring-sybase; do
    echo; echo "+ curl -X POST $API/$n/register?tool=newrelic"
    curl -s -m 660 -X POST "$API/$n/register?tool=newrelic" 2>/dev/null | showres || echo "  (no answer)"
  done
  echo; echo "  New Relic data arrives within a few minutes. The Observability cell shows N in green for each."
else
  echo "  Not registered. Register from Customer > Databases > Observability cell > New Relic."
fi
