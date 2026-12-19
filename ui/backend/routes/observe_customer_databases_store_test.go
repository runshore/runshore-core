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
