package execution

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
)

func startAsync(t *testing.T, script string) map[string]any {
	t.Helper()
	gin.SetMode(gin.TestMode)
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	RunScriptAsync(script, c)
	if w.Code != http.StatusAccepted {
		t.Fatalf("code %d: %s", w.Code, w.Body.String())
	}
	var m map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &m)
	return m
}

func waitDone(t *testing.T, id string) string {
	t.Helper()
	for i := 0; i < 100; i++ {
		executionsMu.RLock()
		st := executions[id].Status
		executionsMu.RUnlock()
		if st != "running" {
			return st
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("%s never finished", id)
	return ""
}

// A double click must not start the same deploy twice: the second request
// gets the first run's id, so the UI keeps following it until it ends.
func TestSecondIdenticalRunJoinsTheFirst(t *testing.T) {
	root := t.TempDir()
	os.MkdirAll(root+"/db-platform", 0o755)
	os.MkdirAll(root+"/ui/backend", 0o755)
	t.Chdir(root)

	a := startAsync(t, "sleep 1; echo first")
	b := startAsync(t, "sleep 1; echo first")
	if a["execution_id"] != b["execution_id"] {
		t.Fatalf("second request started a new run: %v vs %v", a["execution_id"], b["execution_id"])
	}
	if b["joined"] != true {
		t.Errorf("second answer should say joined: %v", b)
	}
	other := startAsync(t, "echo other")
	if other["execution_id"] == a["execution_id"] {
		t.Errorf("a different command must get its own run")
	}
	waitDone(t, a["execution_id"].(string))
	waitDone(t, other["execution_id"].(string))

	// once finished, the same command may run again
	c := startAsync(t, "sleep 1; echo first")
	if c["execution_id"] == a["execution_id"] || c["joined"] == true {
		t.Errorf("finished run should not be joined: %v", c)
	}
	waitDone(t, c["execution_id"].(string))
}
