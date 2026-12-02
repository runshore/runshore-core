package routes

import (
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
)

// fake adapter: every stage passes; verify reports the address and leaves a monitoring password.
const inhouseFakeAdapter = `#!/usr/bin/env bash
echo "CHECK PASS $1 ok"
if [ "$1" = verify ]; then
  echo "RECORD host=inh-acme-shop.inhouse.svc.cluster.local port=3306 user=runshore_monitor database=shop"
  printf 'pw-123\n' > "$IMP_DIR/monitor.pass"
fi
echo "RESULT=OK"
`

func inhouseServer(t *testing.T, adapter string) (*gin.Engine, string) {
	t.Helper()
	r, root := cdbServer(t)
	inhouseFakeCluster(t) // v2: never a real cluster in tests
	RegisterInhouseImports(r)
	script := filepath.Join(root, "inhouse", "import", "mysql", "import.sh")
	_ = os.MkdirAll(filepath.Dir(script), 0o755)
	_ = os.WriteFile(script, []byte(adapter), 0o755)
	return r, root
}

func inhousePost(r *gin.Engine, fields map[string]string, content string) *httptest.ResponseRecorder {
	var body bytes.Buffer
	w := multipart.NewWriter(&body)
	for k, v := range fields {
		_ = w.WriteField(k, v)
	}
	if content != "" {
		fw, _ := w.CreateFormFile("file", "shop.sql")
		_, _ = fw.Write([]byte(content))
	}
	_ = w.Close()
	req := httptest.NewRequest(http.MethodPost, "/api/v1/inhouse/imports", &body)
	req.Header.Set("Content-Type", w.FormDataContentType())
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	return rec
}

var inhouseGood = map[string]string{"customer": "acme", "application": "shop", "name": "shop-mysql", "engine": "mysql", "source": "8.0", "target": "8.4"}

func TestInhouseImportRunsAndAddsInhouseDatabase(t *testing.T) {
	r, _ := inhouseServer(t, inhouseFakeAdapter)
	if w := inhousePost(r, inhouseGood, "-- MySQL dump\nCREATE TABLE t (id int);\n"); w.Code != http.StatusAccepted {
		t.Fatalf("start: %d %s", w.Code, w.Body.String())
	}
	var status string
	for i := 0; i < 100 && status != "done" && status != "failed"; i++ {
		time.Sleep(50 * time.Millisecond)
		w := cdbDo(r, "GET", "/api/v1/inhouse/imports", "")
		var out struct{ Imports []inhouseImport }
		_ = json.Unmarshal(w.Body.Bytes(), &out)
		if len(out.Imports) == 1 {
			status = out.Imports[0].Status
		}
	}
	if status != "done" {
		t.Fatalf("status %q", status)
	}
	if w := cdbDo(r, "GET", "/api/v1/observe/customer-databases?workspace=inhouse", ""); !strings.Contains(w.Body.String(), `"name":"shop-mysql"`) || !strings.Contains(w.Body.String(), `"owner":"inhouse"`) {
		t.Fatalf("inhouse list: %s", w.Body.String())
	}
	if w := cdbDo(r, "GET", "/api/v1/observe/customer-databases?workspace=customer", ""); strings.Contains(w.Body.String(), "shop-mysql") {
		t.Fatalf("customer list must not show it: %s", w.Body.String())
	}
	if w := inhousePost(r, inhouseGood, "x"); w.Code != http.StatusConflict {
		t.Fatalf("same name twice: %d", w.Code)
	}
}

func TestInhouseImportRefusals(t *testing.T) {
	r, _ := inhouseServer(t, inhouseFakeAdapter)
	bad := func(k, v string) map[string]string {
		m := map[string]string{}
		for a, b := range inhouseGood {
			m[a] = b
		}
		m[k] = v
		return m
	}
	for _, f := range []map[string]string{bad("engine", "oracle"), bad("target", "5.7"), bad("name", "Bad Name"), bad("customer", "")} {
		if w := inhousePost(r, f, "x"); w.Code != http.StatusBadRequest {
			t.Fatalf("%v: want 400, got %d %s", f, w.Code, w.Body.String())
		}
	}
	if w := inhousePost(r, inhouseGood, ""); w.Code != http.StatusBadRequest {
		t.Fatalf("no file: %d", w.Code)
	}
}

func TestInhouseImportFailedStageAddsNothing(t *testing.T) {
	r, root := inhouseServer(t, "#!/usr/bin/env bash\necho \"CHECK FAIL $1 refused\"\necho RESULT=FAIL\n")
	_ = inhousePost(r, inhouseGood, "x")
	var job inhouseImport
	for i := 0; i < 100 && job.Status != "failed"; i++ {
		time.Sleep(50 * time.Millisecond)
		var out struct{ Imports []inhouseImport }
		_ = json.Unmarshal(cdbDo(r, "GET", "/api/v1/inhouse/imports", "").Body.Bytes(), &out)
		if len(out.Imports) == 1 {
			job = out.Imports[0]
		}
	}
	if job.Status != "failed" || job.Stages[0].Status != "failed" || job.Stages[1].Status != "waiting" {
		t.Fatalf("job %+v", job)
	}
	// v2: a failed import adds no database record; the Inhouse list shows it as a failed import (not a database)
	customerDBMu.Lock()
	list, _ := loadCustomerDBs(root)
	customerDBMu.Unlock()
	for _, db := range list {
		if db.Name == "shop-mysql" {
			t.Fatalf("a failed import must add no database record: %+v", db)
		}
	}
	if d := inhouseListRows(t, r, "inhouse")["shop-mysql"]; d.Copy != "failed" || !d.Pending || d.ImportID == "" {
		t.Fatalf("the Inhouse list must show the failed import, pending: %+v", d)
	}
}

func TestVersionAtLeast(t *testing.T) {
	for _, c := range []struct {
		a, b string
		want bool
	}{{"8.4", "8.0", true}, {"8.0", "8.0", true}, {"5.7", "8.0", false}, {"16", "13", true}, {"16.1", "16.0", true}} {
		if versionAtLeast(c.a, c.b) != c.want {
			t.Errorf("%s >= %s: want %v", c.a, c.b, c.want)
		}
	}
}

// A shared MySQL restore must target an already-running Database server, not create another
// StatefulSet/PVC. Dropping the imported database must leave that server record intact.
func TestInhouseSharedMySQLServerRestoreAndDatabaseOnlyDrop(t *testing.T) {
	adapter := `#!/usr/bin/env bash
printf '%s|%s|%s\n' "$IMP_SERVER_ID" "$IMP_SERVER_RES" "$IMP_SERVER_SECRET" >> "$R/shared-target.log"
echo "CHECK PASS $1 ok"
if [ "$1" = verify ]; then
  echo "RECORD host=$IMP_SERVER_RES.inhouse.svc.cluster.local port=3306 user=rsmon_test database=shop_mysql"
  printf 'pw-123\n' > "$IMP_DIR/monitor.pass"
fi
echo "RESULT=OK"
`
	r, root := inhouseServer(t, adapter)
	serverID := "acme-mysql-8-4"
	server := inhouseDBServer{ID: serverID, Customer: "acme", Engine: "mysql", Version: "8.4", Resource: "inh-" + serverID,
		Context: "minikube", Scope: "kubernetes", State: "running", Started: time.Now().Format("2006-01-02 15:04:05")}
	if err := saveInhouseServer(root, &server); err != nil {
		t.Fatal(err)
	}
	inhouseFakeSts = inhouseFakeServerSts(serverID, 1, 1)
	inhouseLiveReset()
	fields := map[string]string{}
	for k, v := range inhouseGood {
		fields[k] = v
	}
	fields["serverId"] = serverID
	if w := inhousePost(r, fields, "-- MySQL dump\nCREATE TABLE t (id int);\n"); w.Code != http.StatusAccepted {
		t.Fatalf("shared restore start: %d %s", w.Code, w.Body.String())
	}
	var job inhouseImport
	for i := 0; i < 120; i++ {
		var out struct{ Imports []inhouseImport }
		_ = json.Unmarshal(cdbDo(r, "GET", "/api/v1/inhouse/imports?workspace=inhouse", "").Body.Bytes(), &out)
		if len(out.Imports) == 1 {
			job = out.Imports[0]
			if job.Status == "done" || job.Status == "failed" {
				break
			}
		}
		time.Sleep(50 * time.Millisecond)
	}
	if job.Status != "done" || job.ServerID != serverID {
		t.Fatalf("shared import did not finish against server %s: %+v", serverID, job)
	}
	log, err := os.ReadFile(filepath.Join(root, "shared-target.log"))
	if err != nil || !strings.Contains(string(log), serverID+"|inh-"+serverID+"|inh-"+serverID+"-creds") {
		t.Fatalf("adapter did not receive canonical shared server target: %s (%v)", log, err)
	}
	// The Import list must reflect the shared server's live state, not the import-time state.
	inhouseFakeSts = inhouseFakeServerSts(serverID, 0, 0)
	inhouseLiveReset()
	var stopped struct{ Imports []inhouseImport }
	_ = json.Unmarshal(cdbDo(r, "GET", "/api/v1/inhouse/imports?workspace=inhouse", "").Body.Bytes(), &stopped)
	if len(stopped.Imports) != 1 || stopped.Imports[0].State != "stopped" {
		t.Fatalf("shared import must report the server's stopped state: %+v", stopped.Imports)
	}
	inhouseFakeSts = inhouseFakeServerSts(serverID, 1, 1)
	inhouseLiveReset()
	// Per-database Start/Stop must not scale the shared server.
	if w := cdbDo(r, "POST", "/api/v1/inhouse/imports/"+job.ID+"/stop?workspace=inhouse", ""); w.Code != http.StatusConflict {
		t.Fatalf("shared import Stop must be refused: %d %s", w.Code, w.Body.String())
	}
	// The owning server cannot be dropped while its imported database exists.
	if w := cdbDo(r, "DELETE", "/api/v1/inhouse/servers/"+serverID+"?workspace=inhouse", ""); w.Code != http.StatusConflict {
		t.Fatalf("server Drop with attached database must be refused: %d %s", w.Code, w.Body.String())
	}
	// Dropping the import removes only the database record/job; it keeps the shared server record.
	if w := cdbDo(r, "DELETE", "/api/v1/inhouse/imports/"+job.ID+"?workspace=inhouse", ""); w.Code != http.StatusOK {
		t.Fatalf("database-only Drop: %d %s", w.Code, w.Body.String())
	}
	if got, err := loadInhouseServer(root, serverID); err != nil || got.Resource != server.Resource {
		t.Fatalf("database Drop removed shared server record: %+v (%v)", got, err)
	}
	customerDBMu.Lock()
	rows, _ := loadCustomerDBs(root)
	customerDBMu.Unlock()
	for _, db := range rows {
		if db.Name == job.Name {
			t.Fatalf("database record %s still exists after Drop", job.Name)
		}
	}
}

func TestInhouseSharedMySQLImportRejectsMismatchedServer(t *testing.T) {
	r, root := inhouseServer(t, inhouseFakeAdapter)
	serverID := "acme-mysql-8-4"
	server := inhouseDBServer{ID: serverID, Customer: "acme", Engine: "mysql", Version: "8.4", Resource: "inh-" + serverID,
		Context: "minikube", Scope: "kubernetes", State: "running"}
	if err := saveInhouseServer(root, &server); err != nil {
		t.Fatal(err)
	}
	inhouseFakeSts = inhouseFakeServerSts(serverID, 1, 1)
	inhouseLiveReset()
	fields := map[string]string{}
	for k, v := range inhouseGood {
		fields[k] = v
	}
	fields["customer"] = "other"
	fields["serverId"] = serverID
	if w := inhousePost(r, fields, "x"); w.Code != http.StatusConflict {
		t.Fatalf("mismatched server must be refused: %d %s", w.Code, w.Body.String())
	}
}
