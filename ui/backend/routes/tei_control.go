package routes

import (
	"net/http"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

// RegisterTEIControl serves the AI SEARCH ON / OFF buttons (RunShore 2 r5 phase 10).
//
//	GET  /api/v1/ai/tei   read-only status report
//	POST /api/v1/ai/tei   {"action":"on"} or {"action":"off"}; returns an execution_id
//	                      that the UI polls at /api/v1/environment/status/:execution_id
//
// The scripts are fixed (see teiScripts). This is NOT an Ask AI tool: the assistant's
// tool set is closed and read-only (ai/safety_test.go), so the model cannot call it.
// Like every route here it listens on loopback only and accepts browser calls only
// from the RunShore UI (server_security.go).
func RegisterTEIControl(r *gin.Engine) {
	r.GET("/api/v1/ai/tei", func(c *gin.Context) {
		teiRunQuiet(teiScripts["status"], c)
	})
	r.POST("/api/v1/ai/tei", func(c *gin.Context) {
		body, _ := c.GetRawData()
		d := decideTEIPost(c.GetHeader("Content-Type"), body, teiRunning(teiScriptPrefix))
		if d.Status != http.StatusOK {
			c.JSON(d.Status, gin.H{"status": "error", "error": d.Error})
			return
		}
		teiRunAsync(d.Script, c)
	})
}

// Variables so a test can replace them; in the program they are the real runner.
var (
	teiRunAsync = execution.RunScriptAsync
	teiRunQuiet = execution.RunScriptQuiet
	teiRunning  = execution.ScriptRunning
)
