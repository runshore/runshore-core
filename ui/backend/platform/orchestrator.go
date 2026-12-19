package platform

import "github.com/gin-gonic/gin"

// RegisterOrchestrator registers the Multi-Cloud planning, execution,
// validation and teardown-verification endpoints.
//
// Existing deploy/destroy endpoint shapes are preserved. Cloud selection is
// supplied through ?provider=aws|azure|gcp, allowing the current AWS UI path
// to continue working while Azure and GCP use their own orchestrators.
func RegisterOrchestrator(r *gin.Engine) {
	r.POST("/api/v1/orchestrator/plan", PlanHandler)

	r.POST("/api/v1/orchestrator/deploy/:platform", DeployHandler)
	r.POST("/api/v1/orchestrator/validate", ValidateHandler)
	r.POST("/api/v1/orchestrator/destroy/:platform", DestroyHandler)
}
