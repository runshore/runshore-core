package routes

import (
	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

// RegisterDiskSpace serves the DISK SPACE button (dbplat-free-disk): a
// read-only report of free disk on the Kubernetes nodes and on the Docker
// Desktop disk that local minikube shares. Nothing is removed from here;
// cleanup stays an interactive, ask-first script.
func RegisterDiskSpace(r *gin.Engine) {
	r.GET("/api/v1/disk-space", func(c *gin.Context) {
		execution.RunScriptQuiet("bash scripts/maintenance/free_disk_space.sh --report", c)
	})
}
