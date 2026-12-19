package routes

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
)

// dbplat-admin-safe-values: a value secrets.env cannot hold is refused with a
// reason; spaces and line breaks around a value are dropped; what is saved
// reaches the scripts unchanged when the file is sourced.

func TestCheckStorableValue(t *testing.T) {
	for _, v := range []string{"sk-ant-x9_-", "AKIAABCDEFGH", "eu-west-2", "NRAK-XYZ", "~/sap/media", "pa55w0rd!@#%^*+=,.:?~"} {
		if ok, r := checkStorableValue(v); !ok {
			t.Errorf("%q refused: %s", v, r)
		}
	}
	for _, v := range []string{"API key: sk-ant-1", "a\tb", "a\nb", "a$b", "a`b`", "a'b", "a\"b", "a;b", "a&b", "a|b", "a<b", "a>b", "a(b)", "a\\b"} {
		if ok, _ := checkStorableValue(v); ok {
			t.Errorf("%q accepted", v)
		}
	}
	if ok, _ := validateSingle("ANTHROPIC_API_KEY", "key: sk-ant-api03-x"); ok {
		t.Error("a key pasted with a label must be refused")
	}
	if ok, _ := validateSingle("ANTHROPIC_API_KEY", "abc123"); ok {
		t.Error("an Anthropic key must start with sk-ant-")
	}
}

func adminRepo(t *testing.T) (*gin.Engine, string) {
	t.Helper()
	root := t.TempDir()
	for _, d := range []string{"db-platform", "ui/backend", "shared/secrets/runtime"} {
		if err := os.MkdirAll(filepath.Join(root, d), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	t.Chdir(root)
	gin.SetMode(gin.TestMode)
	r := gin.New()
	RegisterAdminCredentials(r)
	return r, filepath.Join(root, "shared/secrets/runtime/secrets.env")
}

func save(t *testing.T, r *gin.Engine, key, value string) map[string]any {
	t.Helper()
	b, _ := json.Marshal(map[string]string{"key": key, "value": value})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/api/v1/admin/credentials", bytes.NewReader(b)))
	var m map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &m)
	return m
}

func TestAdminSaveRefusesUnsafeAndTrims(t *testing.T) {
	r, env := adminRepo(t)

	m := save(t, r, "ANTHROPIC_API_KEY", "Anthropic API key: sk-ant-api03-abc")
	if m["success"] != false || !strings.Contains(m["reason"].(string), "space") {
		t.Fatalf("labelled key: %v", m)
	}
	if _, err := os.Stat(env); err == nil {
		t.Fatal("nothing may be written when a value is refused")
	}

	if m := save(t, r, "ANTHROPIC_API_KEY", "  sk-ant-api03-abc\n"); m["success"] != true {
		t.Fatalf("trimmed key refused: %v", m)
	}
	data, _ := os.ReadFile(env)
	if !strings.Contains(string(data), "\nANTHROPIC_API_KEY=sk-ant-api03-abc\n") {
		t.Fatalf("not saved trimmed:\n%s", data)
	}
	// what the scripts get when they source the file
	out, err := exec.Command("bash", "-c", "set -e; source \"$0\"; printf %s \"$ANTHROPIC_API_KEY\"", env).CombinedOutput()
	if err != nil || string(out) != "sk-ant-api03-abc" {
		t.Fatalf("source gives %q (%v)", out, err)
	}

	// the AWS pair is refused before its live check runs
	if err := os.WriteFile(env, []byte("AWS_SECRET_ACCESS_KEY=abcdEFGH1234\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if m := save(t, r, "AWS_ACCESS_KEY_ID", "AKIA ABC"); m["success"] != false {
		t.Fatalf("AWS key with a space: %v", m)
	}
	if m := save(t, r, "SPLUNK_ADMIN_PASSWORD", "pa$$word"); m["success"] != false {
		t.Fatalf("password with $: %v", m)
	}
}
