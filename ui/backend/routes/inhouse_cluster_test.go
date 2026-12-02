package routes

// inhouse_cluster_test.go (runshore-inhouse-import-v2): workspace guard, ADMIN settings, scope of a
// context (all four scopes), ASE local only, capacity guard, pinned context, stop / start, auto-stop.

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

var (
	inhouseFakeRunning  int
	inhouseFakeFree     int64
	inhouseFakeSts      string // when set: the statefulset list kubectl returns
	inhouseFakeDisk     int64  // node disk free (v3a)
	inhouseFakeStsErr   bool   // simulate an unavailable StatefulSet inventory
	inhouseFakeNodesErr bool   // simulate an unavailable node inventory
	inhouseFakeStatsErr bool   // simulate unavailable kubelet statistics
)

// No test in this package ever reaches a real cluster: kubectl "fails" unless a test fakes it.
func init() {
	inhouseKubectl = func(string, ...string) ([]byte, error) { return nil, fmt.Errorf("no cluster in tests") }
}

// inhouseFakeCluster: kubectl answers for one local context "minikube" with a node of 8 GiB free.
func inhouseFakeCluster(t *testing.T) {
	t.Helper()
	old := inhouseKubectl
	inhouseFakeRunning, inhouseFakeFree, inhouseFakeSts, inhouseFakeDisk = 0, 8<<30, "", 100<<30
	inhouseFakeStsErr, inhouseFakeNodesErr, inhouseFakeStatsErr = false, false, false
	inhouseLiveReset()
	inhouseAutoStopEvery = 0
	inhouseKubectl = func(kctx string, args ...string) ([]byte, error) {
		a := strings.Join(args, " ")
		switch {
		case strings.HasPrefix(a, "config get-contexts"):
			return []byte("minikube\nother\n"), nil
		case strings.HasPrefix(a, "get statefulset,service,pvc"):
			if strings.Contains(inhouseFakeSts, `"runshore.io/kind":"server"`) {
				return []byte(`{"items":[{}]}`), nil
			}
			return []byte(`{"items":[]}`), nil
		case strings.HasPrefix(a, "get secret"):
			return []byte(`{"items":[]}`), nil
		case strings.HasPrefix(a, "get statefulset") && inhouseFakeStsErr:
			return nil, fmt.Errorf("statefulset inventory unavailable")
		case strings.HasPrefix(a, "get nodes") && inhouseFakeNodesErr:
			return nil, fmt.Errorf("node inventory unavailable")
		case strings.HasPrefix(a, "get --raw") && inhouseFakeStatsErr:
			return nil, fmt.Errorf("node statistics unavailable")
		case strings.HasPrefix(a, "get statefulset") && inhouseFakeSts != "":
			return []byte(inhouseFakeSts), nil
		case strings.HasPrefix(a, "delete "):
			inhouseFakeSts = `{"items":[]}`
			return []byte("deleted"), nil
		case strings.HasPrefix(a, "get statefulset"):
			items := []string{}
			for i := 0; i < inhouseFakeRunning; i++ {
				items = append(items, fmt.Sprintf(`{"metadata":{"labels":{"runshore.io/database":"other-%d"}},"spec":{"replicas":1}}`, i))
			}
			items = append(items, `{"metadata":{"labels":{"runshore.io/database":"stopped-one"}},"spec":{"replicas":0}}`)
			return []byte(`{"items":[` + strings.Join(items, ",") + `]}`), nil
		case strings.HasPrefix(a, "get nodes"):
			return []byte("minikube"), nil
		case strings.HasPrefix(a, "get --raw"):
			return []byte(fmt.Sprintf(`{"node":{"memory":{"availableBytes":%d},"fs":{"availableBytes":%d}}}`, inhouseFakeFree, inhouseFakeDisk)), nil
		}
		return nil, fmt.Errorf("unexpected kubectl %s", a)
	}
	t.Cleanup(func() {
		inhouseKubectl = old
		inhouseLiveReset()
		inhouseFakeStsErr, inhouseFakeNodesErr, inhouseFakeStatsErr = false, false, false
	})
}

// the fake adapter records every stage with the context it was given.
const inhouseCtxAdapter = `#!/usr/bin/env bash
echo "$1 $IMP_KUBE_CONTEXT $IMP_SCOPE $IMP_MEM_LIMIT" >> "$R/stages.log"
echo "CHECK PASS $1 ok"
if [ "$1" = verify ]; then
  echo "RECORD host=h port=3306 user=runshore_monitor database=shop"
  printf 'pw-123\n' > "$IMP_DIR/monitor.pass"
fi
echo "RESULT=OK"
`

func writeInhouseSettings(t *testing.T, root string, kv map[string]string) {
	t.Helper()
	p := filepath.Join(root, "shared", "secrets", "runtime", "secrets.env")
	_ = os.MkdirAll(filepath.Dir(p), 0o700)
	var b strings.Builder
	for k, v := range kv {
		b.WriteString(k + "=" + v + "\n")
	}
	if err := os.WriteFile(p, []byte(b.String()), 0o600); err != nil {
		t.Fatal(err)
	}
}

func writeInhouseScopes(t *testing.T, root string) {
	t.Helper()
	p := filepath.Join(root, "shared", "config", "scopes.json")
	_ = os.MkdirAll(filepath.Dir(p), 0o755)
	_ = os.WriteFile(p, []byte(`{"kubernetes":{"kube_context":"minikube"},"aws":{"kube_context":"database-assessment-platform-eks"},"azure":{"kube_context":"database-assessment-platform-aks"},"gcp":{"kube_context":"database-assessment-platform-gke"}}`), 0o644)
}

func inhouseWaitJob(t *testing.T, r *gin.Engine, name string) inhouseImport {
	t.Helper()
	for i := 0; i < 100; i++ {
		var out struct{ Imports []inhouseImport }
		_ = json.Unmarshal(cdbDo(r, "GET", "/api/v1/inhouse/imports", "").Body.Bytes(), &out)
		for _, j := range out.Imports {
			if j.Name == name && (j.Status == "done" || j.Status == "failed") {
				return j
			}
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("import %s did not finish", name)
	return inhouseImport{}
}

func TestInhouseImportsOnlyInhouseWorkspace(t *testing.T) {
	r, _ := inhouseServer(t, inhouseFakeAdapter)
	for _, ws := range []string{"customer", "demo"} {
		if w := cdbDo(r, "GET", "/api/v1/inhouse/imports?workspace="+ws, ""); w.Code != http.StatusForbidden {
			t.Errorf("GET from %s: want 403, got %d", ws, w.Code)
		}
		if w := cdbDo(r, "POST", "/api/v1/inhouse/imports/x/stop?workspace="+ws, ""); w.Code != http.StatusForbidden {
			t.Errorf("stop from %s: want 403, got %d", ws, w.Code)
		}
		if w := cdbDo(r, "DELETE", "/api/v1/inhouse/imports/x?workspace="+ws, ""); w.Code != http.StatusForbidden {
			t.Errorf("drop from %s: want 403, got %d", ws, w.Code)
		}
	}
	if w := cdbDo(r, "GET", "/api/v1/inhouse/imports?workspace=inhouse", ""); w.Code != http.StatusOK {
		t.Errorf("GET from inhouse: %d", w.Code)
	}
}

func TestInhouseSettingsFromAdmin(t *testing.T) {
	root := t.TempDir()
	if c := loadInhouseConfig(root); c.Context != "" || c.MaxRunning != 2 || c.SpareBytes != 2<<30 || c.AutoStopMin != 120 {
		t.Fatalf("defaults: %+v", c)
	}
	writeInhouseSettings(t, root, map[string]string{"INHOUSE_KUBE_CONTEXT": "k3s", "INHOUSE_MAX_RUNNING": "3", "INHOUSE_SPARE_GIB": "0", "INHOUSE_AUTOSTOP_MINUTES": "0"})
	if c := loadInhouseConfig(root); c.Context != "k3s" || c.MaxRunning != 3 || c.SpareBytes != 0 || c.AutoStopMin != 0 {
		t.Fatalf("set: %+v", c)
	}
	writeInhouseSettings(t, root, map[string]string{"INHOUSE_MAX_RUNNING": "99", "INHOUSE_SPARE_GIB": "-1", "INHOUSE_AUTOSTOP_MINUTES": "2h"})
	if c := loadInhouseConfig(root); c.MaxRunning != 2 || c.SpareBytes != 2<<30 || c.AutoStopMin != 120 {
		t.Fatalf("out of range must fall back to defaults: %+v", c)
	}
	for _, k := range []string{"INHOUSE_KUBE_CONTEXT", "INHOUSE_MAX_RUNNING", "INHOUSE_SPARE_GIB", "INHOUSE_AUTOSTOP_MINUTES"} {
		var def *credentialDef
		for i := range credentialRegistry {
			if credentialRegistry[i].Key == k {
				def = &credentialRegistry[i]
			}
		}
		if def == nil || def.Secret || len(def.Scopes) != 0 || credentialHelp[k] == "" {
			t.Errorf("%s: must be a plain ADMIN setting for every scope, with help", k)
		}
	}
	for v, want := range map[string]bool{"minikube": true, "arn:aws:eks:eu-west-2:1:cluster/database-assessment-platform-eks": true, "gke_p_europe-west2_database-assessment-platform-gke": true, "bad name": false, "a;b": false} {
		if ok, _ := validateSingle("INHOUSE_KUBE_CONTEXT", v); ok != want {
			t.Errorf("context %q: %v, want %v", v, ok, want)
		}
	}
	for v, want := range map[string]bool{"1": true, "10": true, "0": false, "11": false, "x": false} {
		if ok, _ := validateSingle("INHOUSE_MAX_RUNNING", v); ok != want {
			t.Errorf("max running %q: %v, want %v", v, ok, want)
		}
	}
	for v, want := range map[string]bool{"0": true, "32": true, "33": false} {
		if ok, _ := validateSingle("INHOUSE_SPARE_GIB", v); ok != want {
			t.Errorf("spare %q: %v, want %v", v, ok, want)
		}
	}
	for v, want := range map[string]bool{"0": true, "120": true, "1441": false} {
		if ok, _ := validateSingle("INHOUSE_AUTOSTOP_MINUTES", v); ok != want {
			t.Errorf("auto-stop %q: %v, want %v", v, ok, want)
		}
	}
}

// parity: the local scope and each cloud scope are recognised the same way every other reader does.
func TestInhouseScopeOfEveryScope(t *testing.T) {
	root := t.TempDir()
	writeInhouseScopes(t, root)
	for ctx, want := range map[string]string{
		"minikube": "kubernetes",
		"k3s":      "kubernetes",
		"arn:aws:eks:eu-west-2:123:cluster/database-assessment-platform-eks": "aws",
		"database-assessment-platform-eks":                                   "aws",
		"database-assessment-platform-aks":                                   "azure",
		"gke_proj_europe-west2_database-assessment-platform-gke":             "gcp",
	} {
		if got := inhouseScopeOf(root, ctx); got != want {
			t.Errorf("%s: %s, want %s", ctx, got, want)
		}
	}
}

func TestInhouseSybaseLocalOnlyOtherEnginesOnCloud(t *testing.T) {
	r, root := inhouseServer(t, inhouseFakeAdapter)
	writeInhouseScopes(t, root)
	writeInhouseSettings(t, root, map[string]string{"INHOUSE_KUBE_CONTEXT": "database-assessment-platform-aks"})
	ase := map[string]string{"customer": "acme", "application": "shop", "name": "shop-ase", "engine": "sybase", "source": "16.1", "target": "16.1"}
	if w := inhousePost(r, ase, "x"); w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), "local only") {
		t.Fatalf("ASE on Azure: %d %s", w.Code, w.Body.String())
	}
	if w := inhousePost(r, inhouseGood, "-- MySQL dump\n"); w.Code != http.StatusAccepted {
		t.Fatalf("MySQL on Azure: %d %s", w.Code, w.Body.String())
	}
	if j := inhouseWaitJob(t, r, "shop-mysql"); j.Context != "database-assessment-platform-aks" || j.Scope != "azure" {
		t.Fatalf("job cluster: %s / %s", j.Context, j.Scope)
	}
}

func TestInhouseCapacityGuard(t *testing.T) {
	r, _ := inhouseServer(t, inhouseFakeAdapter)
	inhouseFakeRunning = 2 // limit 2 (default); the stopped copy does not count
	if w := inhousePost(r, inhouseGood, "x"); w.Code != http.StatusConflict || !strings.Contains(w.Body.String(), "already run") {
		t.Fatalf("limit: %d %s", w.Code, w.Body.String())
	}
	inhouseFakeRunning, inhouseFakeFree = 1, 5<<29 // 2.5 GiB free; MySQL may use 1 GiB; 2 GiB must stay spare
	if w := inhousePost(r, inhouseGood, "x"); w.Code != http.StatusConflict || !strings.Contains(w.Body.String(), "not enough free memory") {
		t.Fatalf("memory: %d %s", w.Code, w.Body.String())
	}
	inhouseFakeFree = 8 << 30
	if w := inhousePost(r, inhouseGood, "-- MySQL dump\n"); w.Code != http.StatusAccepted {
		t.Fatalf("room: %d %s", w.Code, w.Body.String())
	}
	if j := inhouseWaitJob(t, r, "shop-mysql"); j.Status != "done" || !strings.Contains(fmt.Sprint(j.Stages[1].Checks), "Inhouse copies run on minikube") {
		t.Fatalf("provision must show the capacity checks: %+v", j.Stages[1])
	}
}

// Kubernetes inventory and kubelet-stat failures must block a new copy. Treating an
// unreadable inventory as zero copies or unreadable memory as unlimited capacity is unsafe.
func TestInhouseCapacityFailsClosedWhenClusterDataUnavailable(t *testing.T) {
	cases := []struct {
		name string
		set  func()
	}{
		{name: "statefulset API unavailable", set: func() { inhouseFakeStsErr = true }},
		{name: "malformed statefulset JSON", set: func() { inhouseFakeSts = "not-json" }},
		{name: "node inventory unavailable", set: func() { inhouseFakeNodesErr = true }},
		{name: "kubelet statistics unavailable", set: func() { inhouseFakeStatsErr = true }},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			inhouseFakeCluster(t)
			tc.set()
			checks, ok := inhouseCapacity(inhouseConfig{MaxRunning: 2, SpareBytes: 2 << 30}, "minikube", "mysql", "")
			if ok {
				t.Fatalf("capacity must fail closed when %s", tc.name)
			}
			if first := inhouseFirstFail(checks); first == "" {
				t.Fatalf("expected a FAIL check for %s; checks: %+v", tc.name, checks)
			}
		})
	}
}

func TestInhouseContextPinnedStopStartAutoStop(t *testing.T) {
	r, root := inhouseServer(t, inhouseCtxAdapter)
	if w := inhousePost(r, inhouseGood, "-- MySQL dump\n"); w.Code != http.StatusAccepted {
		t.Fatalf("start: %d %s", w.Code, w.Body.String())
	}
	j := inhouseWaitJob(t, r, "shop-mysql")
	if j.Status != "done" || j.State != "running" || j.Context != "minikube" || j.Started == "" {
		t.Fatalf("job: %+v", j)
	}
	// ADMIN now points elsewhere: this copy keeps using its own cluster
	writeInhouseSettings(t, root, map[string]string{"INHOUSE_KUBE_CONTEXT": "other"})
	if w := cdbDo(r, "POST", "/api/v1/inhouse/imports/"+j.ID+"/stop?workspace=inhouse", ""); w.Code != http.StatusOK {
		t.Fatalf("stop: %d %s", w.Code, w.Body.String())
	}
	if w := cdbDo(r, "POST", "/api/v1/inhouse/imports/"+j.ID+"/start?workspace=inhouse", ""); w.Code != http.StatusOK {
		t.Fatalf("start again: %d %s", w.Code, w.Body.String())
	}
	log, _ := os.ReadFile(filepath.Join(root, "stages.log"))
	for _, want := range []string{"provision minikube kubernetes 1Gi", "stop minikube", "start minikube"} {
		if !strings.Contains(string(log), want) {
			t.Errorf("stages.log lacks %q:\n%s", want, log)
		}
	}
	// auto-stop: not yet, then after the ADMIN time (120 min by default)
	writeInhouseSettings(t, root, map[string]string{})
	if got := inhouseAutoStopPass(root, time.Now().Add(time.Hour)); len(got) != 0 {
		t.Fatalf("stopped too early: %v", got)
	}
	if got := inhouseAutoStopPass(root, time.Now().Add(3*time.Hour)); len(got) != 1 || got[0] != "shop-mysql" {
		t.Fatalf("auto-stop: %v", got)
	}
	// a registered copy is neither auto-stopped nor stopped by hand
	_ = cdbDo(r, "POST", "/api/v1/inhouse/imports/"+j.ID+"/start?workspace=inhouse", "")
	customerDBMu.Lock()
	list, _ := loadCustomerDBs(root)
	for i := range list {
		if list[i].Name == "shop-mysql" {
			list[i].Tools = map[string]bool{"newrelic": true}
		}
	}
	_ = saveCustomerDBs(root, list)
	customerDBMu.Unlock()
	if got := inhouseAutoStopPass(root, time.Now().Add(3*time.Hour)); len(got) != 0 {
		t.Fatalf("a registered copy must keep running: %v", got)
	}
	if w := cdbDo(r, "POST", "/api/v1/inhouse/imports/"+j.ID+"/stop?workspace=inhouse", ""); w.Code != http.StatusConflict {
		t.Fatalf("stop of a registered copy: want 409, got %d", w.Code)
	}
}

func inhouseListRows(t *testing.T, r *gin.Engine, ws string) map[string]customerDBView {
	t.Helper()
	inhouseLiveReset()
	var out struct{ Databases []customerDBView }
	_ = json.Unmarshal(cdbDo(r, "GET", "/api/v1/observe/customer-databases?workspace="+ws, "").Body.Bytes(), &out)
	rows := map[string]customerDBView{}
	for _, d := range out.Databases {
		rows[d.Name] = d
	}
	return rows
}

// The Inhouse list shows every RunShore-owned instance: finished copies (running / stopped, from the
// live StatefulSet), failed imports, and orphans (an instance with no import), which Drop removes.
func TestInhouseListShowsEveryInstance(t *testing.T) {
	r, root := inhouseServer(t, inhouseFakeAdapter)
	pg := filepath.Join(root, "inhouse", "import", "postgresql", "import.sh")
	_ = os.MkdirAll(filepath.Dir(pg), 0o755)
	_ = os.WriteFile(pg, []byte("#!/usr/bin/env bash\necho \"CHECK FAIL $1 refused\"\necho RESULT=FAIL\n"), 0o755)
	sts := func(items ...string) string { return `{"items":[` + strings.Join(items, ",") + `]}` }
	item := func(name, image string, replicas, ready int) string {
		return fmt.Sprintf(`{"metadata":{"labels":{"runshore.io/database":%q,"runshore.io/customer":"acme"}},"spec":{"replicas":%d,"template":{"spec":{"containers":[{"image":%q}]}}},"status":{"readyReplicas":%d}}`, name, replicas, image, ready)
	}
	if w := inhousePost(r, inhouseGood, "-- MySQL dump\n"); w.Code != http.StatusAccepted {
		t.Fatalf("mysql: %d %s", w.Code, w.Body.String())
	}
	inhouseWaitJob(t, r, "shop-mysql")
	pgJob := map[string]string{"customer": "acme", "application": "shop", "name": "shop-pg", "engine": "postgresql", "source": "16", "target": "16"}
	if w := inhousePost(r, pgJob, "-- PostgreSQL dump\n"); w.Code != http.StatusAccepted {
		t.Fatalf("pg: %d %s", w.Code, w.Body.String())
	}
	inhouseWaitJob(t, r, "shop-pg")

	inhouseFakeSts = sts(item("shop-mysql", "percona/percona-server:8.0", 1, 1), item("lost-one", "percona/percona-server-mongodb:7.0", 1, 1))
	rows := inhouseListRows(t, r, "inhouse")
	if d := rows["shop-mysql"]; d.Copy != "running" || d.ImportID == "" || d.Pending {
		t.Errorf("finished copy: %+v", d)
	}
	if d := rows["shop-pg"]; d.Copy != "failed" || !d.Pending || !strings.Contains(d.Note, "validate") {
		t.Errorf("failed import: %+v", d)
	}
	if d := rows["lost-one"]; d.Copy != "orphan" || !d.Pending || d.Engine != "mongodb" || d.Customer != "acme" {
		t.Errorf("orphan: %+v", d)
	}
	if rows := inhouseListRows(t, r, "customer"); len(rows) != 0 {
		t.Errorf("CUSTOMER must not see Inhouse rows: %v", rows)
	}

	inhouseFakeSts = sts(item("shop-mysql", "percona/percona-server:8.0", 0, 0))
	if d := inhouseListRows(t, r, "inhouse")["shop-mysql"]; d.Copy != "stopped" {
		t.Errorf("scaled to 0 must show stopped: %+v", d)
	}
	inhouseFakeSts = sts()
	if d := inhouseListRows(t, r, "inhouse")["shop-mysql"]; d.Copy != "missing" {
		t.Errorf("no instance must show missing: %+v", d)
	}

	// orphan Drop: only a real orphan, only from INHOUSE
	inhouseFakeSts = sts(item("lost-one", "percona/percona-server-mongodb:7.0", 1, 1))
	inhouseLiveReset()
	if w := cdbDo(r, "DELETE", "/api/v1/inhouse/orphans/lost-one?workspace=customer", ""); w.Code != http.StatusForbidden {
		t.Errorf("orphan drop from CUSTOMER: %d", w.Code)
	}
	if w := cdbDo(r, "DELETE", "/api/v1/inhouse/orphans/shop-mysql?workspace=inhouse", ""); w.Code != http.StatusConflict {
		t.Errorf("a copy with an import is not an orphan: %d", w.Code)
	}
	if w := cdbDo(r, "DELETE", "/api/v1/inhouse/orphans/lost-one?workspace=inhouse", ""); w.Code != http.StatusOK {
		t.Fatalf("orphan drop: %d %s", w.Code, w.Body.String())
	}
	if _, still := inhouseListRows(t, r, "inhouse")["lost-one"]; still {
		t.Error("the orphan must be gone after Drop")
	}
}
