package routes

// inhouse_servers_test.go (runshore-inhouse-v3a): the Plan (fits, tight, does not fit, headroom from ADMIN),
// the server lifecycle (create, one per customer + engine + version, stop, start, drop, auto-stop), the
// refusals, and that a server instance is never listed as an orphan database.

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
)

// the fake server adapter records each stage with what it was given.
const inhouseFakeServerAdapter = `#!/usr/bin/env bash
echo "$1 $SRV_ID $SRV_KUBE_CONTEXT $SRV_VOLUME_GIB $SRV_MEM_LIMIT" >> "$R/srv.log"
echo "CHECK PASS $1 ok"
echo "RESULT=OK"
`

func inhouseServersSetup(t *testing.T) (*gin.Engine, string) {
	t.Helper()
	r, root := inhouseServer(t, inhouseFakeAdapter)
	for _, e := range []string{"mysql", "postgresql", "mongodb", "sybase"} {
		p := filepath.Join(root, "inhouse", "server", e, "server.sh")
		_ = os.MkdirAll(filepath.Dir(p), 0o755)
		_ = os.WriteFile(p, []byte(inhouseFakeServerAdapter), 0o755)
	}
	return r, root
}

func inhouseServerPost(r *gin.Engine, query, body string) (int, map[string]any) {
	w := cdbDo(r, "POST", "/api/v1/inhouse/servers?workspace=inhouse"+query, body)
	var out map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &out)
	return w.Code, out
}

func inhouseServerState(t *testing.T, r *gin.Engine, id string) inhouseDBServer {
	t.Helper()
	var out struct{ Servers []inhouseDBServer }
	inhouseLiveReset()
	_ = json.Unmarshal(cdbDo(r, "GET", "/api/v1/inhouse/servers?workspace=inhouse", "").Body.Bytes(), &out)
	for _, s := range out.Servers {
		if s.ID == id {
			return s
		}
	}
	return inhouseDBServer{}
}

func inhouseServerWait(t *testing.T, r *gin.Engine, id, want string) inhouseDBServer {
	t.Helper()
	var s inhouseDBServer
	for i := 0; i < 100; i++ {
		if s = inhouseServerState(t, r, id); s.State == want {
			return s
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("%s: state %q, want %q (%s)", id, s.State, want, s.Message)
	return s
}

// the live StatefulSet list as kubectl would show the server (kind=server)
func inhouseFakeServerSts(id string, replicas, ready int) string {
	return fmt.Sprintf(`{"items":[{"metadata":{"labels":{"runshore.io/database":%q,"runshore.io/kind":"server","runshore.io/customer":"acme"}},"spec":{"replicas":%d,"template":{"spec":{"containers":[{"image":"percona/percona-server:8.0"}]}}},"status":{"readyReplicas":%d}}]}`, id, replicas, ready)
}

func TestInhouseServerPlanAdvice(t *testing.T) {
	r, root := inhouseServersSetup(t)
	body := `{"customer":"acme","engine":"mysql","version":"8.0","expectedMB":700}`
	// 700 MB x 1.3 + 1024 MB = 1934 MB -> a 2 GiB volume; 100 GiB disk free -> fits
	code, out := inhouseServerPost(r, "&plan=1", body)
	plan, _ := out["plan"].(map[string]any)
	if code != http.StatusOK || plan["fits"] != true || plan["volumeGiB"] != float64(2) || !strings.Contains(fmt.Sprint(plan["advice"]), "it fits") {
		t.Fatalf("fits: %d %v", code, out)
	}
	if _, err := os.Stat(filepath.Join(root, inhouseServerDir)); err == nil {
		t.Fatal("a plan alone must create nothing")
	}
	// 2.2 GiB free: the 2 GiB volume fits, but less than 30% headroom would remain -> stop and advise
	inhouseFakeDisk = 22 << 30 / 10
	_, out = inhouseServerPost(r, "&plan=1", body)
	plan, _ = out["plan"].(map[string]any)
	if plan["fits"] != false || !strings.Contains(fmt.Sprint(plan["advice"]), "headroom") || !strings.Contains(fmt.Sprint(plan["advice"]), "cloud scope") {
		t.Fatalf("tight: %v", out)
	}
	// 1 GiB free: does not fit; create is refused with the advice and nothing is made
	inhouseFakeDisk = 1 << 30
	code, out = inhouseServerPost(r, "", body)
	if code != http.StatusConflict || !strings.Contains(fmt.Sprint(out["error"]), "engineers to add storage") {
		t.Fatalf("does not fit: %d %v", code, out)
	}
	if _, err := os.Stat(filepath.Join(root, inhouseServerDir)); err == nil {
		t.Fatal("a refused server must create nothing")
	}
	// ADMIN headroom 0: the 2.2 GiB node now takes the 2 GiB volume (700 MB + 1024 MB = 2 GiB)
	inhouseFakeDisk = 22 << 30 / 10
	writeInhouseSettings(t, root, map[string]string{"INHOUSE_HEADROOM_PERCENT": "0"})
	_, out = inhouseServerPost(r, "&plan=1", body)
	if plan, _ = out["plan"].(map[string]any); plan["fits"] != true {
		t.Fatalf("headroom 0: %v", out)
	}
	if c := loadInhouseConfig(root); c.HeadroomPct != 0 {
		t.Fatalf("headroom from ADMIN: %+v", c)
	}
	for v, want := range map[string]bool{"0": true, "30": true, "90": true, "91": false, "x": false} {
		if ok, _ := validateSingle("INHOUSE_HEADROOM_PERCENT", v); ok != want {
			t.Errorf("headroom %q: %v, want %v", v, ok, want)
		}
	}
}

func TestInhouseServerLifecycle(t *testing.T) {
	r, root := inhouseServersSetup(t)
	body := `{"customer":"acme","engine":"mysql","version":"8.0","expectedMB":700}`
	if code, out := inhouseServerPost(r, "", body); code != http.StatusAccepted {
		t.Fatalf("create: %d %v", code, out)
	}
	id := "acme-mysql-8-0"
	inhouseFakeSts = inhouseFakeServerSts(id, 1, 1)
	s := inhouseServerWait(t, r, id, "running")
	if s.Resource != "inh-"+id || s.Context != "minikube" || s.VolumeGiB != 2 || s.Started == "" {
		t.Fatalf("server: %+v", s)
	}
	if code, _ := inhouseServerPost(r, "", body); code != http.StatusConflict {
		t.Fatalf("one server per customer, engine and version: %d", code)
	}
	if code, _ := inhouseServerPost(r, "", `{"customer":"acme","engine":"mysql","version":"8.4","expectedMB":700}`); code != http.StatusAccepted {
		t.Fatalf("another version is another server: %d", code)
	}
	inhouseServerWait(t, r, "acme-mysql-8-4", "missing") // created, but not in the fake cluster's list
	if w := cdbDo(r, "POST", "/api/v1/inhouse/servers/"+id+"/stop?workspace=inhouse", ""); w.Code != http.StatusAccepted {
		t.Fatalf("stop: %d %s", w.Code, w.Body.String())
	}
	inhouseFakeSts = inhouseFakeServerSts(id, 0, 0)
	inhouseServerWait(t, r, id, "stopped")
	if w := cdbDo(r, "POST", "/api/v1/inhouse/servers/"+id+"/start?workspace=inhouse", ""); w.Code != http.StatusAccepted {
		t.Fatalf("start: %d %s", w.Code, w.Body.String())
	}
	inhouseFakeSts = inhouseFakeServerSts(id, 1, 1)
	inhouseServerWait(t, r, id, "running")
	// auto-stop: not yet, then after the ADMIN time (120 minutes)
	if got := inhouseAutoStopPass(root, time.Now().Add(time.Hour)); len(got) != 0 {
		t.Fatalf("stopped too early: %v", got)
	}
	if got := inhouseAutoStopPass(root, time.Now().Add(3*time.Hour)); strings.Join(got, ",") != id+",acme-mysql-8-4" && strings.Join(got, ",") != "acme-mysql-8-4,"+id {
		t.Fatalf("auto-stop: %v", got)
	}
	if w := cdbDo(r, "DELETE", "/api/v1/inhouse/servers/"+id+"?workspace=inhouse", ""); w.Code != http.StatusAccepted {
		t.Fatalf("drop: %d %s", w.Code, w.Body.String())
	}
	for i := 0; i < 100; i++ {
		if _, err := loadInhouseServer(root, id); err != nil {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	if _, err := loadInhouseServer(root, id); err == nil {
		t.Fatal("drop must remove the server's record")
	}
	log, _ := os.ReadFile(filepath.Join(root, "srv.log"))
	for _, want := range []string{"create " + id + " minikube 2 1Gi", "stop " + id, "start " + id, "drop " + id} {
		if !strings.Contains(string(log), want) {
			t.Errorf("srv.log lacks %q:\n%s", want, log)
		}
	}
}

func TestInhouseServerRecreateAfterKubernetesDrop(t *testing.T) {
	r, root := inhouseServersSetup(t)
	body := `{"customer":"acme","engine":"mysql","version":"8.0","expectedMB":700}`
	if code, _ := inhouseServerPost(r, "", body); code != http.StatusAccepted {
		t.Fatalf("initial create: %d", code)
	}
	id := "acme-mysql-8-0"
	inhouseFakeSts = inhouseFakeServerSts(id, 1, 1)
	inhouseServerWait(t, r, id, "running")
	// Simulate a completed Kubernetes deletion whose process left server.json behind.
	inhouseFakeSts = `{"items":[]}`
	released := false
	for i := 0; i < 100; i++ {
		if inhouseServerOpMu.TryLock() {
			inhouseServerOpMu.Unlock()
			released = true
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if !released {
		t.Fatal("initial server operation did not finish")
	}
	if code, out := inhouseServerPost(r, "&plan=1", body); code != http.StatusOK {
		t.Fatalf("plan after completed drop should recover stale metadata: %d %v", code, out)
	}
	if _, err := loadInhouseServer(root, id); err == nil {
		t.Fatal("stale server metadata was not cleared after Kubernetes confirmed all resources absent")
	}
	if code, out := inhouseServerPost(r, "", body); code != http.StatusAccepted {
		t.Fatalf("recreate after drop: %d %v", code, out)
	}
	inhouseServerWait(t, r, id, "missing") // fake adapter completes; no StatefulSet is present in this test
}

func TestInhouseServerRefusals(t *testing.T) {
	r, root := inhouseServersSetup(t)
	for _, b := range []string{
		`{"customer":"acme","engine":"oracle","version":"19","expectedMB":700}`,
		`{"customer":"acme","engine":"mysql","version":"9.9","expectedMB":700}`,
		`{"customer":"Bad Name","engine":"mysql","version":"8.0","expectedMB":700}`,
		`{"customer":"acme","engine":"mysql","version":"8.0","expectedMB":0}`,
	} {
		if code, out := inhouseServerPost(r, "", b); code != http.StatusBadRequest {
			t.Errorf("%s: want 400, got %d %v", b, code, out)
		}
	}
	if w := cdbDo(r, "GET", "/api/v1/inhouse/servers?workspace=customer", ""); w.Code != http.StatusForbidden {
		t.Errorf("from CUSTOMER: %d", w.Code)
	}
	writeInhouseScopes(t, root)
	writeInhouseSettings(t, root, map[string]string{"INHOUSE_KUBE_CONTEXT": "database-assessment-platform-eks"})
	if code, out := inhouseServerPost(r, "", `{"customer":"acme","engine":"sybase","version":"16.1","expectedMB":700}`); code != http.StatusBadRequest || !strings.Contains(fmt.Sprint(out["error"]), "local only") {
		t.Errorf("ASE on AWS: %d %v", code, out)
	}
	// on a cloud the disk is the cloud's: the plan warns, it does not refuse
	_, out := inhouseServerPost(r, "&plan=1", `{"customer":"acme","engine":"postgresql","version":"16","expectedMB":700}`)
	if plan, _ := out["plan"].(map[string]any); plan["fits"] != true || !strings.Contains(fmt.Sprint(plan["checks"]), "aws's disk service") {
		t.Errorf("PostgreSQL on AWS: %v", out)
	}
}

// A server's instance is listed in Database servers, never as an orphan database; orphan Drop refuses it.
func TestInhouseServersAreNotOrphans(t *testing.T) {
	r, _ := inhouseServersSetup(t)
	inhouseFakeSts = inhouseFakeServerSts("acme-mysql-8-0", 1, 1)
	if _, found := inhouseListRows(t, r, "inhouse")["acme-mysql-8-0"]; found {
		t.Error("a server must not appear as an orphan database")
	}
	inhouseLiveReset()
	if w := cdbDo(r, "DELETE", "/api/v1/inhouse/orphans/acme-mysql-8-0?workspace=inhouse", ""); w.Code != http.StatusConflict {
		t.Errorf("orphan drop of a server: %d %s", w.Code, w.Body.String())
	}
}

func TestInhouseServerHasImportJobs(t *testing.T) {
	root := t.TempDir()
	job := inhouseImport{
		ID: "job-1", Name: "wordpress", ServerID: "acme-mysql-8-0", Status: "done",
	}
	if err := os.MkdirAll(inhouseJobDir(root, job.ID), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := saveInhouseImport(root, &job); err != nil {
		t.Fatal(err)
	}
	if !inhouseServerHasImportJobs(root, "acme-mysql-8-0") {
		t.Fatal("server with an attached import record must be protected")
	}
	if inhouseServerHasImportJobs(root, "another-mysql-8-0") {
		t.Fatal("server without attached import records must not be blocked")
	}
}
