package execution

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func addJob(t *testing.T, id, status, script string, age time.Duration) {
	t.Helper()
	executionsMu.Lock()
	executions[id] = &ExecutionStatus{ID: id, Status: status, Script: script, StartedAt: time.Now().Add(-age).Format(time.RFC3339)}
	executionsMu.Unlock()
	t.Cleanup(func() { executionsMu.Lock(); delete(executions, id); executionsMu.Unlock() })
}

func TestRunningJobsNamesOnlyRunningJobsWithoutTheCommand(t *testing.T) {
	addJob(t, "rj-1", "running", "TOKEN=hidden SCOPE=kubernetes db-platform/mysql/deploy/kubernetes/deploy.sh --pw hidden", 4*time.Minute)
	addJob(t, "rj-2", "success", "SCOPE=aws db-platform/postgres/deploy/kubernetes/deploy.sh", time.Minute)
	addJob(t, "rj-3", "running", "bash scripts/maintenance/tei_control.sh on", 0)
	jobs := RunningJobs()
	if len(jobs) != 2 {
		t.Fatalf("want 2 running jobs, got %+v", jobs)
	}
	if jobs[0].Summary != "MYSQL DEPLOY (kubernetes), running for 4 min" {
		t.Fatalf("summary: %q", jobs[0].Summary)
	}
	if jobs[1].Name != "TEI CONTROL" {
		t.Fatalf("name: %q", jobs[1].Name)
	}
	for _, j := range jobs {
		if strings.Contains(j.Summary+j.Name, "hidden") {
			t.Fatal("the command line must not be shown")
		}
	}
	if left := UnconfirmedJobs([]string{"rj-1"}); len(left) != 1 || left[0].ID != "rj-3" {
		t.Fatalf("unconfirmed: %+v", left)
	}
	if left := UnconfirmedJobs([]string{"rj-1", "rj-3"}); len(left) != 0 {
		t.Fatalf("all confirmed, got %+v", left)
	}
}

func TestEveryDatabaseGetsAName(t *testing.T) {
	for _, db := range []string{"mysql", "postgres", "mongodb", "sybase", "maxdb"} {
		if got := jobName("SCOPE=aws db-platform/" + db + "/deploy/kubernetes/deploy.sh"); got != strings.ToUpper(db)+" DEPLOY" {
			t.Fatalf("%s: %q", db, got)
		}
	}
}

func TestLostInRestart(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "runtime", "executions")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	write := func(name, text string) {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(text), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	started := time.Unix(0, 1798880130000000000)
	const id = "20270102_085034_1798879834203791083"

	write("20270102_085034_mysql.log", "PXC health: 1/3 (216s)\n")
	got, ok := lostInRestart(root, id, started)
	if !ok || got.Status != "error" || !strings.Contains(got.Output, "[INTERRUPTED]") || !strings.Contains(got.Output, "1/3") {
		t.Fatalf("cut off: %v %+v", ok, got)
	}
	write("20270102_085034_mysql.log", "work\n\n====\n EXECUTION COMPLETE\n====\nFinished: x\nStatus:   success\n")
	if got, ok = lostInRestart(root, id, started); !ok || got.Status != "success" || strings.Contains(got.Output, "INTERRUPTED") {
		t.Fatalf("finished before the restart: %v %+v", ok, got)
	}
	if _, ok = lostInRestart(root, id, time.Unix(0, 1798879000000000000)); ok {
		t.Fatal("a job newer than this backend was not lost in a restart")
	}
	for _, bad := range []string{"", "nope", "../../etc/passwd", "*_1798879834203791083"} {
		if _, ok = lostInRestart(root, bad, started); ok {
			t.Fatalf("%q must stay unknown", bad)
		}
	}
}
