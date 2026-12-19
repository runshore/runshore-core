package routes

import (
	"fmt"
	"net/http"

	"database-assessment-platform/execution"
	"database-assessment-platform/platform"

	"github.com/gin-gonic/gin"
)

// workloadRuntime maps the externally selected platform scope to the
// workload implementation directory.
//
// Docker uses the Docker implementation.
// Kubernetes, VM, and cloud Kubernetes-backed scopes use the Kubernetes
// implementation.
func workloadRuntime(scope string) (string, error) {
	switch scope {
	case "", "docker":
		return "docker", nil

	case "kubernetes", "aws", "azure", "gcp":
		return "kubernetes", nil

	default:
		return "", fmt.Errorf("unsupported workload scope: %s", scope)
	}
}

// workloadScriptPath resolves the real, on-disk workload script path for
// a given database, runtime, and action (start/stop/status).
//
// MySQL uses its top-level dispatcher because that dispatcher branches
// internally on scope.
//
// MongoDB now uses the common Kubernetes workload lifecycle.
//
// Sybase has a Kubernetes workload implementation including status.sh.
func workloadScriptPath(dbName, runtimeDir, action string) (string, bool) {
	if dbName == "mysql" {
		return "bash db-platform/mysql/workload/" + action + ".sh", true
	}

	return "bash db-platform/" + dbName + "/workload/" + runtimeDir + "/" + action + ".sh", true
}

func notImplementedWorkload(c *gin.Context, dbName, runtimeDir, action string) {
	c.JSON(http.StatusOK, gin.H{
		"success": false,
		"output": fmt.Sprintf(
			"[NOT IMPLEMENTED] %s workload %s is not implemented for %s scope.",
			dbName,
			action,
			runtimeDir,
		),
	})
}

// RegisterWorkload registers endpoints used to control and inspect
// assessment workloads.
func RegisterWorkload(r *gin.Engine) {

	wl := r.Group("/api/v1/workload")

	wl.GET("/status/:database", func(c *gin.Context) {

		dbName := platform.NormalizeDB(c.Param("database"))

		if !platform.ValidPlatforms[dbName] {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "unknown database",
			})
			return
		}

		runtimeDir, err := workloadRuntime(c.Query("scope"))
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": err.Error(),
			})
			return
		}

		scriptPath, ok := workloadScriptPath(dbName, runtimeDir, "status")
		if !ok {
			notImplementedWorkload(c, dbName, runtimeDir, "status")
			return
		}

		execution.RunScriptQuiet(scriptPath, c)
	})

	wl.POST("/start/:database", func(c *gin.Context) {

		dbName := platform.NormalizeDB(c.Param("database"))

		if !platform.ValidPlatforms[dbName] {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "unknown database",
			})
			return
		}

		runtimeDir, err := workloadRuntime(c.Query("scope"))
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": err.Error(),
			})
			return
		}

		scriptPath, ok := workloadScriptPath(dbName, runtimeDir, "start")
		if !ok {
			notImplementedWorkload(c, dbName, runtimeDir, "start")
			return
		}

		execution.RunScriptAsync(scriptPath, c)
	})

	wl.POST("/stop/:database", func(c *gin.Context) {

		dbName := platform.NormalizeDB(c.Param("database"))

		if !platform.ValidPlatforms[dbName] {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "unknown database",
			})
			return
		}

		runtimeDir, err := workloadRuntime(c.Query("scope"))
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": err.Error(),
			})
			return
		}

		scriptPath, ok := workloadScriptPath(dbName, runtimeDir, "stop")
		if !ok {
			notImplementedWorkload(c, dbName, runtimeDir, "stop")
			return
		}

		execution.RunScriptAsync(scriptPath, c)
	})

}
