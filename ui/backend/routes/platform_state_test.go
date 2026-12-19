package routes

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/gin-gonic/gin"
)

func psServer(t *testing.T, script string) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)
	root := t.TempDir()
	if script != "" {
		p := filepath.Join(root, platformStateScript)
		_ = os.MkdirAll(filepath.Dir(p), 0o755)
		_ = os.WriteFile(p, []byte(script), 0o755)
	}
	old := platformStateRoot
	platformStateRoot = func() (string, error) { return root, nil }
	t.Cleanup(func() { platformStateRoot = old })
	r := gin.New()
	r.GET("/api/v1/environment/state/:scope", platformStateHandler)
	return r
}

func psGet(t *testing.T, r *gin.Engine, scope string) (int, platformState) {
	t.Helper()
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/api/v1/environment/state/"+scope, nil))
	var s platformState
	_ = json.Unmarshal(w.Body.Bytes(), &s)
	return w.Code, s
}

func TestPlatformStateReadyAndScopePassed(t *testing.T) {
	r := psServer(t, "#!/usr/bin/env bash\n[ \"$SCOPE\" = aws ] && [ \"$RESOLVE_SCOPE_READONLY\" = 1 ] || { echo STATE=down; exit 0; }\necho noise\necho STATE=ready\necho CONTEXT=database-assessment-platform-eks\necho NODES=3/3\necho REASON=ok\n")
	code, s := psGet(t, r, "aws")
	if code != 200 || !s.Ready || s.Context != "database-assessment-platform-eks" || s.Nodes != "3/3" || s.Scope != "aws" {
		t.Fatalf("got %d %+v", code, s)
	}
}

func TestPlatformStateDownAndUnknown(t *testing.T) {
	r := psServer(t, "#!/usr/bin/env bash\necho STATE=down\necho REASON=the minikube cluster does not answer\n")
	if _, s := psGet(t, r, "kubernetes"); s.Ready || s.Reason == "" {
		t.Fatalf("down must not be ready: %+v", s)
	}
	if code, _ := psGet(t, r, "docker"); code != http.StatusBadRequest {
		t.Fatalf("unknown scope: want 400, got %d", code)
	}
	if _, s := psGet(t, psServer(t, ""), "gcp"); s.Ready {
		t.Fatal("a missing script must not be ready")
	}
}

func TestParsePlatformStateNoStateLine(t *testing.T) {
	if s := parsePlatformState("azure", "garbage\n"); s.Ready || s.State != "down" {
		t.Fatalf("no STATE line must be down: %+v", s)
	}
}
