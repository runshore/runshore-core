package routes

import (
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
)

func clientAppsTestEngine() *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	RegisterClientApps(r)
	return r
}

func TestClientAppScriptsAreFixed(t *testing.T) {
	want := map[string]string{
		"wordpress/start":           "RUNSHORE_NO_BROWSER=1 bash tools/client-apps/runshore_apps.sh start wordpress",
		"idurar/stop":               "bash tools/client-apps/runshore_apps.sh stop idurar",
		"django/workload-start":     "bash tools/client-apps/django/workload.sh start --minutes 5",
		"sybasejava/workload-stop":  "bash tools/client-apps/sybase-java/workload.sh stop",
		"sybasejava/workload-start": "bash tools/client-apps/sybase-java/workload.sh start --minutes 5",
	}
	for k, w := range want {
		p := strings.SplitN(k, "/", 2)
		a, ok := findClientApp(p[0])
		if !ok {
			t.Fatalf("app %s not found", p[0])
		}
		got, ok := clientAppScript(a, p[1])
		if !ok || got != w {
			t.Errorf("%s: got %q, want %q", k, got, w)
		}
	}
}

func TestClientAppRejectsUnknownAppAndAction(t *testing.T) {
	old := clientAppRun
	defer func() { clientAppRun = old }()
	clientAppRun = func(script string, c *gin.Context) {
		t.Errorf("runner called for a refused request: %q", script)
		c.JSON(http.StatusAccepted, gin.H{})
	}
	r := clientAppsTestEngine()
	for _, path := range []string{
		"/api/v1/client-apps/nope/start",
		"/api/v1/client-apps/wordpress/rm",
		"/api/v1/client-apps/wordpress/start;rm",
		"/api/v1/client-apps/..%2f..%2fetc/start",
	} {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(http.MethodPost, path, nil))
		if w.Code == http.StatusAccepted {
			t.Errorf("%s: accepted, want refused", path)
		}
	}
}

func TestClientAppActionRunsFixedScript(t *testing.T) {
	old := clientAppRun
	defer func() { clientAppRun = old }()
	var ran string
	clientAppRun = func(script string, c *gin.Context) {
		ran = script
		c.JSON(http.StatusAccepted, gin.H{"status": "running", "execution_id": "test"})
	}
	r := clientAppsTestEngine()
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/api/v1/client-apps/wordpress/workload-start", nil))
	if w.Code != http.StatusAccepted {
		t.Fatalf("got %d, want 202: %s", w.Code, w.Body.String())
	}
	if ran != "bash tools/client-apps/wordpress/workload.sh start --minutes 5" {
		t.Errorf("ran %q", ran)
	}
}

func TestClientAppWorkloadPID(t *testing.T) {
	dir := t.TempDir()
	oldDir, oldCmd := clientAppStateDir, clientAppProcessCommand
	defer func() { clientAppStateDir, clientAppProcessCommand = oldDir, oldCmd }()
	clientAppStateDir = func() string { return dir }

	sj, _ := findClientApp("sybasejava")
	wp, _ := findClientApp("wordpress")

	// no PID file
	if pid := clientAppWorkloadPID(wp); pid != 0 {
		t.Errorf("no pid file: got %d", pid)
	}
	os.WriteFile(filepath.Join(dir, "wordpress-workload.pid"), []byte("4242\n"), 0o600)
	os.WriteFile(filepath.Join(dir, "sybasejava-workload.pid"), []byte("4343"), 0o600)

	// process gone (stale PID file)
	clientAppProcessCommand = func(int) string { return "" }
	if pid := clientAppWorkloadPID(wp); pid != 0 {
		t.Errorf("stale pid: got %d", pid)
	}
	// PID reused by something else
	clientAppProcessCommand = func(int) string { return "/usr/bin/vim notes.txt" }
	if pid := clientAppWorkloadPID(wp); pid != 0 {
		t.Errorf("reused pid: got %d", pid)
	}
	// the real workload
	clientAppProcessCommand = func(int) string { return "php /x/tools/client-apps/wordpress/workload.php run" }
	if pid := clientAppWorkloadPID(wp); pid != 4242 {
		t.Errorf("running workload: got %d, want 4242", pid)
	}
	// Customer Orders: the app itself is not its workload (both markers needed)
	clientAppProcessCommand = func(int) string { return "java -jar sybase-customer-orders-1.0.0.jar" }
	if pid := clientAppWorkloadPID(sj); pid != 0 {
		t.Errorf("app process counted as workload: got %d", pid)
	}
	clientAppProcessCommand = func(int) string {
		return "java -jar sybase-customer-orders-1.0.0.jar --spring.profiles.active=workload"
	}
	if pid := clientAppWorkloadPID(sj); pid != 4343 {
		t.Errorf("sybasejava workload: got %d, want 4343", pid)
	}
}

func TestClientAppsStatus(t *testing.T) {
	dir := t.TempDir()
	oldDir, oldPort := clientAppStateDir, clientAppPortOpen
	defer func() { clientAppStateDir, clientAppPortOpen = oldDir, oldPort }()
	clientAppStateDir = func() string { return dir }
	clientAppPortOpen = func(p int) bool { return p == 8088 || p == 3307 }

	r := clientAppsTestEngine()
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/api/v1/client-apps", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("got %d", w.Code)
	}
	var body struct {
		Apps []map[string]any `json:"apps"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if len(body.Apps) != 4 {
		t.Fatalf("got %d apps, want 4", len(body.Apps))
	}
	if body.Apps[0]["id"] != "wordpress" || body.Apps[0]["app_up"] != true || body.Apps[0]["db_link_up"] != true {
		t.Errorf("wordpress: %v", body.Apps[0])
	}
	if body.Apps[2]["app_up"] != false {
		t.Errorf("django should be down: %v", body.Apps[2])
	}
	if _, leaked := body.Apps[0]["Markers"]; leaked {
		t.Errorf("internal fields leaked: %v", body.Apps[0])
	}
}

// dbplat-client-apps-ipv6: a port open on ::1 only (Vite on "localhost") counts as open.
func TestClientAppPortOpenIPv6Only(t *testing.T) {
	ln, err := net.Listen("tcp", "[::1]:0")
	if err != nil {
		t.Skip("IPv6 loopback not available here")
	}
	port := ln.Addr().(*net.TCPAddr).Port
	if !clientAppPortOpen(port) {
		ln.Close()
		t.Fatalf("port %d listening on ::1 only was reported closed", port)
	}
	ln.Close()
	if clientAppPortOpen(port) {
		t.Fatalf("port %d reported open after its listener closed", port)
	}
}
