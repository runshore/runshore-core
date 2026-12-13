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
	g.PUT("/:name/password", changeCustomerDatabasePasswordHandler) // runshore-cdb-password-v1
	g.POST("/:name/backup", customerDatabaseBackupHandler)
	g.GET("/:name/backups", customerDatabaseBackupsHandler)
	g.GET("/:name/backups/:id", customerDatabaseBackupDownloadHandler)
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
	ws, ok := requestWorkspace(c)
	if !ok {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Unknown workspace '" + c.Query("workspace") + "'."})
		return
	}
	demos := demoDatabaseSource()
	views := append(customerDBViews(visibleCustomerDBs(list, demos)), demoDBViews(list, demos)...)
	if ws == OwnerInhouse { // runshore-inhouse-import-v2: every RunShore-owned instance is listed
		views = inhouseDBViews(root, views)
	}
	c.JSON(http.StatusOK, gin.H{"databases": viewsOwnedBy(views, ws)})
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
	in.AppURL = strings.TrimSpace(in.AppURL) // runshore-cdb-appurl-v1
	// runshore-workspace-scope: a database added from a workspace is owned by that workspace.
	if ws, ok := requestWorkspace(c); !ok {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Unknown workspace '" + c.Query("workspace") + "'."})
		return
	} else if ws != "" {
		if o := strings.TrimSpace(in.Owner); o != "" && o != ws {
			c.JSON(http.StatusForbidden, gin.H{"error": "A database added from the " + ownerWorkspaces[ws] + " workspace is owned by it."})
			return
		}
		in.Owner = ws
	}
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
	if workspaceRefused(c, name, list[idx].Owner) { // runshore-workspace-scope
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
	// runshore-demo-monitor-v1: Monitor for demo databases reads their registrations (demo_db_monitor.go)
	if rec == nil && isDemoDBName(name) && action == "monitor" {
		demoDBMonitor(c, name)
		return
	}
	if rec == nil && isDemoDBName(name) {
		c.JSON(http.StatusConflict, gin.H{"error": name + " is a demo database RunShore deployed. Test, register, discover, activity, assess and monitor for demo databases arrive in the next step."})
		return
	}
	if rec == nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "No customer database called " + name + "."})
		return
	}
	if workspaceRefused(c, name, rec.Owner) { // runshore-workspace-scope
		return
	}
	if !dbActionAllowed(rec.Owner, action) {
		c.JSON(http.StatusForbidden, gin.H{"error": dbActionRefusal(rec.Owner, action)})
		return
	}
	if action == "discover" {
		switch strings.ToLower(rec.Engine) {
		case "mysql", "postgresql", "mongodb":
		default:
			c.JSON(http.StatusForbidden, gin.H{"error": "Read-only discovery is currently supported for PostgreSQL, MySQL and MongoDB only."})
			return
		}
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
	// runshore-monitor-all: Monitor (no ?tool) asks every tool the database is registered with.
	monitorAll := action == "monitor" && tool == "pmm"
	var checks []customerDBCheck
	var result, address, output string
	var allReading json.RawMessage
	var allCollectors []collectorStatus
	if monitorAll {
		checks, result, allReading, allCollectors = customerDBMonitorAll(root, *rec)
	} else {
		checks, result, address, output = runCustomerDBToolScript(root, *rec, action, tool)
	}

	var discovery *customerDBDiscovery
	var activity *customerDBActivity
	var monitor json.RawMessage
	var collectors []collectorStatus
	if monitorAll {
		monitor, collectors = allReading, allCollectors
	} else if action == "monitor" {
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
	if workspaceRefused(c, name, list[idx].Owner) { // runshore-workspace-scope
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
