package routes

import (
	"database-assessment-platform/plan"

	"github.com/gin-gonic/gin"
)

// RegisterAll registers every route group supported by the API.
func RegisterAll(r *gin.Engine) {
	RegisterInsights(r) // dbplat-insights

	// Core services.
	RegisterHealth(r)
	RegisterScope(r)
	RegisterEnvironmentControl(r)

	// Platform services.
	RegisterConnectionInfo(r)
	RegisterPMMWebAccess(r)
	RegisterSplunkWebAccess(r)
	RegisterCloudOwner(r)               // dbplat-cloud-owner: GET /api/v1/cloud-owner (read-only)
	RegisterObserveCustomerDatabases(r) // dbplat-observe-api: OBSERVE customer databases (/api/v1/observe/...)
	RegisterInhouseImports(r)           // runshore-inhouse-import: INHOUSE dump imports (/api/v1/inhouse/imports)
	RegisterPlatform(r)
	RegisterPlatformKubernetes(r)
	RegisterScoreboard(r)

	// Database operations.
	RegisterWorkload(r)
	RegisterClientApps(r) // dbplat-client-apps
	RegisterHA(r)

	// Registration services.
	RegisterRegistration(r)
	RegisterRegistrationStatus(r)
	RegisterReplicationStatus(r)

	// Planning.
	plan.RegisterRoutes(r)

	// Administration.
	RegisterAdmin(r)
	RegisterAdminCredentials(r)
	RegisterAdminSetupChecklist(r) // runshore-setup-checklist-v1

	// Resource monitoring.
	RegisterStats(r)
	RegisterDiskSpace(r) // dbplat-free-disk

	// r5 phase 10: Ask AI meaning search on/off (fixed actions only).
	RegisterTEIControl(r)

	// Logs.
	RegisterLogs(r)
}
