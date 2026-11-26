package routes

import (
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
