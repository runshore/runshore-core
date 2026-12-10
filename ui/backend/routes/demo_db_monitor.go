package routes

// runshore-demo-monitor-v1: Monitor (DEMO) for the demo databases RunShore deployed.
//
// The Monitor screen calls POST /api/v1/observe/customer-databases/<name>/monitor
// for every database on screen. Demo databases (demo-postgresql, demo-mysql,
// demo-mongodb, demo-sybase) have no customer record, so that call used to
// answer 409 "arrive in the next step" and Monitor showed "Not available yet".
//
// For a demo database this answers from the registration discovery the
// Platform status panel already uses (registration_status.go): for each
// observability tool, is THIS database registered with it, on its own evidence
// (PMM inventory, the New Relic integration config, a Splunk event that really
// arrived). A tool that cannot monitor the engine is shown as not supported
// (PMM and SAP ASE), never as missing. Read-only: nothing is registered,
// changed or restarted.

import (
	"net/http"
	"strings"

	"database-assessment-platform/platform"

	"github.com/gin-gonic/gin"
)

// demoDBRegistrationLookup answers "is database registered with tool" for the
// Kubernetes-based scopes (a variable so tests can replace it).
var demoDBRegistrationLookup = discoverKubernetesRegistration

// demoDBEngine turns demo-postgresql into postgresql.
func demoDBEngine(name string) string { return strings.TrimPrefix(name, "demo-") }

// demoDBMonitorResult returns the check lines and one collector line per tool.
func demoDBMonitorResult(name string) ([]customerDBCheck, []collectorStatus) {
	engine := demoDBEngine(name)
	database := platform.NormalizeDB(engine)
	checks := []customerDBCheck{}
	collectors := []collectorStatus{}
	registered := 0
	for _, t := range collectorTools {
		if !t.supports(engine) {
			collectors = append(collectors, collectorStatus{
				Tool: t.ID, Label: t.Label, Status: "not_supported",
				Detail: t.Label + " does not support " + engine,
			})
			continue
		}
		ok, ref, reason := demoDBRegistrationLookup(database, t.ID)
		if ok {
			registered++
			collectors = append(collectors, collectorStatus{Tool: t.ID, Label: t.Label, Status: "registered", Detail: ref})
			text := t.Label + ": registered"
			if ref != "" {
				text += " (" + ref + ")"
			}
			checks = append(checks, customerDBCheck{Status: "PASS", Text: text})
			continue
		}
		collectors = append(collectors, collectorStatus{Tool: t.ID, Label: t.Label, Status: "not_registered", Detail: reason})
		text := t.Label + ": not registered"
		if reason != "" {
			text += " -- " + reason
		}
		checks = append(checks, customerDBCheck{Status: "WARN", Text: text})
	}
	if registered == 0 {
		checks = append(checks, customerDBCheck{
			Status: "WARN",
			Text:   name + " is not registered with any monitoring tool yet (Choose observability, then Register).",
		})
	}
	return checks, collectors
}

// demoDBMonitor answers the Monitor check for a demo database.
func demoDBMonitor(c *gin.Context, name string) {
	checks, collectors := demoDBMonitorResult(name)
	c.JSON(http.StatusOK, gin.H{
		"message":    "Monitoring check completed for " + name + ".",
		"checks":     checks,
		"monitor":    nil,
		"collectors": collectors,
	})
}
