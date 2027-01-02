package execution

import (
	"fmt"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
)

// processStarted is when this backend started. The list of executions lives in
// memory, so a job that began before this moment was lost in a restart.
var processStarted = time.Now()

// RunningJob describes a running job in words an operator recognises. It never
// carries the full command line: only the script's own path and the scope.
type RunningJob struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Scope     string `json:"scope,omitempty"`
	StartedAt string `json:"started_at"`
	Summary   string `json:"summary"`
}

var (
	jobScriptPath = regexp.MustCompile(`[A-Za-z0-9_./-]+\.sh\b`)
	jobScope      = regexp.MustCompile(`(?:^|\s)SCOPE=["']?([a-z0-9_-]+)`)
	executionIDRe = regexp.MustCompile(`^(\d{8}_\d{6})_(\d{19})$`)
)

// jobName turns "SCOPE=aws db-platform/mysql/deploy/kubernetes/deploy.sh" into
// "MYSQL DEPLOY". Any other script keeps its file name.
func jobName(script string) string {
	p := jobScriptPath.FindString(script)
	if p == "" {
		return "RUNSHORE JOB"
	}
	name := strings.ReplaceAll(strings.TrimSuffix(path.Base(p), ".sh"), "_", " ")
	parts := strings.Split(p, "/")
	for i, part := range parts {
		if part == "db-platform" && i+1 < len(parts)-1 {
			name = parts[i+1] + " " + name
			break
		}
	}
	return strings.ToUpper(name)
}

func jobAge(d time.Duration) string {
	if d < time.Minute {
		return "less than a minute"
	}
	if d < time.Hour {
		return fmt.Sprintf("%d min", int(d.Minutes()))
	}
	return fmt.Sprintf("%d h %d min", int(d.Hours()), int(d.Minutes())%60)
}

// RunningJobs lists every job that a restart of RunShore would cut off, oldest first.
func RunningJobs() []RunningJob {
	executionsMu.RLock()
	defer executionsMu.RUnlock()
	jobs := []RunningJob{}
	for _, e := range executions {
		if e == nil || e.Status != "running" {
			continue
		}
		job := RunningJob{ID: e.ID, Name: jobName(e.Script), StartedAt: e.StartedAt}
		job.Summary = job.Name
		if m := jobScope.FindStringSubmatch(e.Script); m != nil {
			job.Scope = m[1]
			job.Summary += " (" + job.Scope + ")"
		}
		if t, err := time.Parse(time.RFC3339, e.StartedAt); err == nil {
			job.Summary += ", running for " + jobAge(time.Since(t))
		}
		jobs = append(jobs, job)
	}
	sort.Slice(jobs, func(i, j int) bool { return jobs[i].ID < jobs[j].ID })
	return jobs
}

// UnconfirmedJobs returns the running jobs whose IDs the operator has not confirmed.
func UnconfirmedJobs(confirmed []string) []RunningJob {
	ok := map[string]bool{}
	for _, id := range confirmed {
		ok[id] = true
	}
	left := []RunningJob{}
	for _, job := range RunningJobs() {
		if !ok[job.ID] {
			left = append(left, job)
		}
	}
	return left
}

// lostInRestart answers for a job that an earlier backend process started. Its
// audit log is still on disk: a finished job keeps its real result, an unfinished
// one is reported as interrupted instead of "execution not found".
func lostInRestart(repoRoot, executionID string, started time.Time) (ExecutionStatus, bool) {
	m := executionIDRe.FindStringSubmatch(executionID)
	if m == nil {
		return ExecutionStatus{}, false
	}
	nanos, err := strconv.ParseInt(m[2], 10, 64)
	if err != nil || !time.Unix(0, nanos).Before(started) {
		return ExecutionStatus{}, false
	}
	result := ExecutionStatus{
		ID:        executionID,
		Status:    "error",
		StartedAt: time.Unix(0, nanos).Format(time.RFC3339),
	}
	logs, _ := filepath.Glob(filepath.Join(repoRoot, "runtime", "executions", m[1]+"_*.log"))
	if len(logs) == 1 { // two jobs in the same second: do not guess
		if data, readErr := os.ReadFile(logs[0]); readErr == nil {
			result.Log = logs[0]
			result.Output = strings.TrimSpace(string(data))
			if i := strings.LastIndex(result.Output, "\n EXECUTION COMPLETE\n"); i >= 0 {
				for _, line := range strings.Split(result.Output[i:], "\n") {
					if s, found := strings.CutPrefix(line, "Status:"); found {
						result.Status = strings.TrimSpace(s)
						return result, true
					}
				}
			}
		}
	}
	result.Error = "interrupted: RunShore restarted while this job was running"
	result.Output = strings.TrimSpace(result.Output + "\n\n[INTERRUPTED] RunShore restarted at " +
		started.Format("15:04:05") + " while this job was running, so the job was cut off.\n" +
		"[INFO] This is not a failure of the database itself. Check its status, then run the job again.")
	return result, true
}

// WriteRunningJobs serves the list as JSON, or as plain lines for shell scripts.
func WriteRunningJobs(c *gin.Context) {
	jobs := RunningJobs()
	if c.Query("format") == "text" {
		var b strings.Builder
		for _, job := range jobs {
			b.WriteString(job.Summary + "\n")
		}
		c.String(http.StatusOK, b.String())
		return
	}
	c.JSON(http.StatusOK, gin.H{"jobs": jobs})
}
