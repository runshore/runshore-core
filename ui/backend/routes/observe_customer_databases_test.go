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
		"engine not yet":  strings.Replace(cdbGood, `"engine":"mysql"`, `"engine":"postgresql"`, 1),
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
