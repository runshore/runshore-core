package routes

import (
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"github.com/gin-gonic/gin"
)

func TestPMMWebAccessStatus(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := ln.Addr().String()
	if got := pmmWebAccessStatus(addr); got != "RUNNING" {
		t.Errorf("listening port: got %q, want RUNNING", got)
	}
	_ = ln.Close()
	if got := pmmWebAccessStatus(addr); got != "STOPPED" {
		t.Errorf("closed port: got %q, want STOPPED", got)
	}
}

// fakeRepo builds a minimal repository whose web_access.sh prints out and
// exits with code.
func fakeRepo(t *testing.T, out string, code int) {
	t.Helper()
	root := t.TempDir()
	for _, d := range []string{"db-platform", filepath.Join("ui", "backend"), filepath.Dir(pmmWebAccessScript)} {
		if err := os.MkdirAll(filepath.Join(root, d), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	script := "#!/usr/bin/env bash\n[ \"$1\" = start ] || exit 9\nprintf '%s\\n' '" + out + "'\nexit " + string(rune('0'+code)) + "\n"
	if err := os.WriteFile(filepath.Join(root, pmmWebAccessScript), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Chdir(filepath.Join(root, "ui", "backend"))

	// dbplat-kubectl-timeout: run with a PATH that holds only bash, so the handler
	// never calls the real kubectl (whose speed depends on the machine: 28 s seen on
	// Windows WSL2). The fake script needs nothing but bash.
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

func postWebAccess(t *testing.T) (int, map[string]any) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	RegisterPMMWebAccess(r)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/api/v1/pmm/web-access", nil))
	var body map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("bad JSON %q: %v", w.Body.String(), err)
	}
	return w.Code, body
}

func TestEnsurePMMWebAccessStartsTunnel(t *testing.T) {
	fakeRepo(t, " PMM LOCAL WEB ACCESS READY", 0)
	code, body := postWebAccess(t)
	if code != http.StatusOK || body["ok"] != true || body["started"] != true || body["url"] != pmmWebAccessURL {
		t.Fatalf("got %d %v", code, body)
	}
}

func TestEnsurePMMWebAccessAlreadyRunning(t *testing.T) {
	fakeRepo(t, "[OK] PMM local web access already running.", 0)
	code, body := postWebAccess(t)
	if code != http.StatusOK || body["ok"] != true || body["started"] != false {
		t.Fatalf("got %d %v", code, body)
	}
}

func TestEnsurePMMWebAccessReportsScriptError(t *testing.T) {
	fakeRepo(t, "[ERROR] PMM service not found in namespace pmm", 1)
	code, body := postWebAccess(t)
	if code != http.StatusBadGateway || body["ok"] != false {
		t.Fatalf("got %d %v", code, body)
	}
	if msg, _ := body["error"].(string); msg != "[ERROR] PMM service not found in namespace pmm" {
		t.Fatalf("error message not passed through: %q", msg)
	}
}
