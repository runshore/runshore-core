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

	// Remove all assessment containers, PMM registrations and workload
	// artefacts without requiring a graceful shutdown.
	admin.POST("/force-teardown", func(c *gin.Context) {

		script := `
echo "=== FORCING SYSTEM MONITORING TEARDOWN ==="

docker exec -i pmm-client pmm-admin remove external postgres-assessment-metrics >/dev/null 2>&1 || true
docker exec -i pmm-client pmm-admin remove mysql mysql-assessment >/dev/null 2>&1 || true
docker exec -i pmm-client pmm-admin remove mongodb mongodb-assessment >/dev/null 2>&1 || true

docker rm -f \
    postgres-assessment \
    mysql-assessment \
    mongodb-assessment \
    sybase-assessment \
    pmm-client \
    pmm-server \
    >/dev/null 2>&1 || true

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
	admin.POST("/reset-stack", func(c *gin.Context) {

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

			cmd := exec.Command("bash", "scripts/runtime/manage-stack.sh", "reset")
			cmd.Dir = repoRoot

			// Not Wait()ing deliberately: this process is about to be
			// killed by the child script anyway, and the child script
			// runs to completion independently of that.
			_ = cmd.Start()
		}()
	})
}
