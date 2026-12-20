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
		Message string            `json:"message"`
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
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/register?tool=datadog", ""); w.Code != 400 {
		t.Fatalf("datadog (not built): want 400, got %d %s", w.Code, w.Body.String())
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
