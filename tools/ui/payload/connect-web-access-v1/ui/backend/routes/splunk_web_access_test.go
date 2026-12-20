package routes

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"github.com/gin-gonic/gin"
)

// fakeSplunkRepo builds a minimal repository whose Splunk web_access.sh prints
// out and exits with code. Same approach as fakeRepo in pmm_web_access_test.go.
func fakeSplunkRepo(t *testing.T, out string, code int) {
	t.Helper()
	root := t.TempDir()
	for _, d := range []string{"db-platform", filepath.Join("ui", "backend"), filepath.Dir(splunkWebAccessScript)} {
		if err := os.MkdirAll(filepath.Join(root, d), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	script := "#!/usr/bin/env bash\n[ \"$1\" = start ] || exit 9\nprintf '%s\\n' '" + out + "'\nexit " + string(rune('0'+code)) + "\n"
	if err := os.WriteFile(filepath.Join(root, splunkWebAccessScript), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Chdir(filepath.Join(root, "ui", "backend"))

	// Only bash on PATH: the handler never calls the real kubectl.
	bin := filepath.Join(root, "bin")
	if err := os.MkdirAll(bin, 0o755); err != nil {
		t.Fatal(err)
	}
	bashPath, err := exec.LookPath("bash")
	if err != nil {
		t.Skip("bash not found")
	}
	if err := os.Symlink(bashPath, filepath.Join(bin, "bash")); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", bin)
}

func postSplunkWebAccess(t *testing.T) (int, map[string]any) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	RegisterSplunkWebAccess(r)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/api/v1/splunk/web-access", nil))
	var body map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("bad JSON %q: %v", w.Body.String(), err)
	}
	return w.Code, body
}

func TestEnsureSplunkWebAccessStartsTunnel(t *testing.T) {
	fakeSplunkRepo(t, "[OK] Splunk Web port-forward started", 0)
	code, body := postSplunkWebAccess(t)
	if code != http.StatusOK || body["ok"] != true || body["started"] != true || body["url"] != splunkWebAccessURL {
		t.Fatalf("got %d %v", code, body)
	}
}

func TestEnsureSplunkWebAccessAlreadyRunning(t *testing.T) {
	fakeSplunkRepo(t, "[OK] Splunk Web forwarding healthy", 0)
	code, body := postSplunkWebAccess(t)
	if code != http.StatusOK || body["ok"] != true || body["started"] != false {
		t.Fatalf("got %d %v", code, body)
	}
}

func TestEnsureSplunkWebAccessFailure(t *testing.T) {
	fakeSplunkRepo(t, "[ERROR] Splunk Web forwarder started but Web endpoint did not become healthy", 1)
	code, body := postSplunkWebAccess(t)
	if code != http.StatusBadGateway || body["ok"] != false || body["error"] == "" {
		t.Fatalf("got %d %v", code, body)
	}
}
