package routes

import (
	"fmt"
	"net/http"
	"os/exec"
	"time"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

// RegisterAdmin registers administrative endpoints used to recover or
// forcibly clean up the local assessment environment.
func RegisterAdmin(r *gin.Engine) {

	admin := r.Group("/api/v1/admin")

	// Remove leftover workload pid/log files without requiring a graceful
	// shutdown. (The containerd edition has no Docker containers to remove.)
	admin.POST("/force-teardown", func(c *gin.Context) {

		script := `
echo "=== FORCING SYSTEM MONITORING TEARDOWN ==="

rm -f /tmp/*_workload.pid /tmp/*_workload.log

echo "[SUCCESS] Environment fully scrubbed."
`

		execution.RunScript(script, c)
	})

	// Restart the whole application stack (proxy, frontend, backend) via
	// manage-stack.sh reset. Deliberately NOT built on execution.RunScript
	// (used everywhere else) -- that pattern waits synchronously for the
	// command and streams its result back over this same HTTP response,
	// but manage-stack.sh reset's own shutdown_stack step kills this Go
	// backend process itself (`pkill -f "${GO_SIGNATURE}"`) as part of
	// what it does. A handler can't wait for a command to finish when
	// that command kills the handler's own process partway through --
	// the request would just drop, every time, even on a fully
	// successful reset.
	//
	// Instead: respond first, then trigger the actual reset from a
	// detached goroutine after a short delay so the HTTP response has
	// time to actually reach the client before this process dies. The
	// spawned "bash manage-stack.sh reset" itself survives fine --
	// shutdown_stack's pkill only matches the Go binary's own command
	// line, not the shell script invoking it, so the script keeps
	// running (and calls startup_stack, bringing everything back
	// including a fresh Go backend) independently of this process's
	// death.
	//
	// A restart cuts off every running job. The request must therefore name the
	// running jobs the operator confirmed ("confirmed_jobs"); any other running job
	// is answered with 409 and the list, and nothing is restarted.
	admin.GET("/running-jobs", execution.WriteRunningJobs)

	admin.POST("/reset-stack", func(c *gin.Context) {

		var request struct {
			ConfirmedJobs []string `json:"confirmed_jobs"`
		}
		_ = c.ShouldBindJSON(&request) // no body: nothing was confirmed
		if jobs := execution.UnconfirmedJobs(request.ConfirmedJobs); len(jobs) > 0 {
			c.JSON(http.StatusConflict, gin.H{
				"success": false,
				"error":   "jobs are running; a restart would cut them off and needs confirmation",
				"jobs":    execution.RunningJobs(),
			})
			return
		}

		repoRoot, err := execution.RepositoryRoot()
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"success": false,
				"error":   fmt.Sprintf("resolve repository root: %v", err),
			})
			return
		}

		c.JSON(http.StatusOK, gin.H{
			"success": true,
			"output":  "[INFO] Full stack reset triggered (scripts/runtime/manage-stack.sh reset). This backend process restarts as part of that -- reload the page in a few seconds.",
		})

		go func() {
			time.Sleep(750 * time.Millisecond)

			cmd := exec.Command("bash", "scripts/runtime/manage-stack.sh", "reset", "--yes") // confirmed above
			cmd.Dir = repoRoot

			// Not Wait()ing deliberately: this process is about to be
			// killed by the child script anyway, and the child script
			// runs to completion independently of that.
			_ = cmd.Start()
		}()
	})
}
