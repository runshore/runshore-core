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
	"net/url"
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
	Database   string `json:"database,omitempty"`
	User       string `json:"user"`
	Registered bool   `json:"registered"`
	// Tools: the observability tools other than PMM this database is registered with (runshore-cdb-tools).
	// PMM keeps its own field, Registered, so earlier records and screens read the same.
	Tools       map[string]bool `json:"tools,omitempty"`
	LastChecked string          `json:"lastChecked,omitempty"`
	LastResult  string          `json:"lastResult,omitempty"`
	Address     string          `json:"address,omitempty"`
	// Owner decides what RunShore may do (db_permissions.go); Environment is a report label only.
	Owner       string `json:"owner"`
	Environment string `json:"environment,omitempty"`
	// AppURL: the customer's application address, optional (runshore-cdb-appurl-v1). RunShore only opens it in a browser tab.
	AppURL string `json:"appUrl,omitempty"`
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
	// INHOUSE (runshore-inhouse-import-v2): the copy's state, found live in namespace inhouse with its import job.
	ImportID string `json:"importId,omitempty"` // the import this copy came from
	ServerID string `json:"serverId,omitempty"` // shared Inhouse database server; lifecycle is server-level
	Copy     string `json:"copy,omitempty"`     // running | stopped | starting | missing | importing | failed | orphan
	Note     string `json:"note,omitempty"`     // one line explaining Copy
	Pending  bool   `json:"pending,omitempty"`  // not a database yet: an import in progress or failed, or an orphan instance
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
var customerDBTools = map[string]string{"pmm": "PMM", "newrelic": "New Relic", "splunk": "Splunk"} // runshore-cdb-splunk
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
	if problem := validateCustomerAppURL(in.AppURL); problem != "" { // runshore-cdb-appurl-v1
		return problem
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
	AppURL      string `json:"appUrl"` // runshore-cdb-appurl-v1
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
	in.AppURL = strings.TrimSpace(e.AppURL) // runshore-cdb-appurl-v1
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

// runshore-cdb-appurl-v1: the customer's application address is optional. When given it must be a plain http or https
// address with a host and no user name or password in it; RunShore only opens it in a new browser tab.
func validateCustomerAppURL(s string) string {
	if s == "" {
		return ""
	}
	u, err := url.Parse(s)
	if len(s) > 300 || err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" || u.User != nil ||
		strings.ContainsAny(s, " \"'<>`") {
		return "Application URL: an http:// or https:// address, for example http://192.0.2.10:8080 (up to 300 characters, no user name or password in it)."
	}
	return ""
}
