package routes

import (
	"net/http"

	"database-assessment-platform/execution"
	"database-assessment-platform/platform"

	"github.com/gin-gonic/gin"
)

// RegisterHA registers database-specific Kubernetes HA failover operations.
func RegisterHA(r *gin.Engine) {
	ha := r.Group("/api/v1/ha")

	ha.POST("/failover/:database", func(c *gin.Context) {
		dbName := platform.NormalizeDB(c.Param("database"))

		scriptPath := ""

		switch dbName {
		case "mysql":
			scriptPath = "db-platform/mysql/failover/kubernetes/run_failover.sh"

		case "postgres":
			scriptPath = "db-platform/postgres/failover/kubernetes/run_failover.sh"

		case "mongodb":
			scriptPath = "db-platform/mongodb/failover/kubernetes/run_failover.sh"

		default:
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "HA failover is currently implemented for MySQL, PostgreSQL, and MongoDB",
			})
			return
		}

		scope := c.Query("scope")

		if scope != "kubernetes" {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "HA failover is currently implemented for Kubernetes scope only",
			})
			return
		}

		execution.RunScriptAsync(scriptPath, c)
	})
}
