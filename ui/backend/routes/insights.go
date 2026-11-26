package routes

// insights.go (dbplat-insights) -- the DATABASE panel's Insights > Report.
//
//	POST /api/v1/insights/:platform?scope=<kubernetes|aws|azure|gcp|docker>
//
// Runs platform/lib/insights.sh <database> <scope> the same way as every other
// long action (execution.RunScriptAsync: audit log, live output, polled status).
// Read-only: the report reads the workload output, the results ledger and the
// monitoring tools, and saves itself under runtime/evidence/insights/<scope>/.

import (
	"fmt"
	"net/http"
	"strings"

	"database-assessment-platform/execution"
	"database-assessment-platform/platform"

	"github.com/gin-gonic/gin"
)

var insightsScopes = map[string]bool{"docker": true, "kubernetes": true, "aws": true, "azure": true, "gcp": true}

// insightsCommand validates the database and scope (both from fixed lists, so
// nothing from the request reaches the shell unchecked) and returns the script.
func insightsCommand(database, scope string) (string, error) {
	db := platform.NormalizeDB(database)
	if !platform.ValidPlatforms[db] {
		return "", fmt.Errorf("unknown database: %s", database)
	}
	scope = strings.ToLower(strings.TrimSpace(scope))
	if !insightsScopes[scope] {
		return "", fmt.Errorf("unsupported scope: %s", scope)
	}
	return fmt.Sprintf("bash platform/lib/insights.sh %s %s", db, scope), nil
}

// RegisterInsights registers the Insights report route.
func RegisterInsights(r *gin.Engine) {
	r.POST("/api/v1/insights/:platform", func(c *gin.Context) {
		script, err := insightsCommand(c.Param("platform"), c.Query("scope"))
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "output": err.Error()})
			return
		}
		execution.RunScriptAsync(script, c)
	})
}
