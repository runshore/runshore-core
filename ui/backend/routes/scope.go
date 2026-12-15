package routes

import (
	"net/http"
	"strings"

	"database-assessment-platform/model"
	"database-assessment-platform/scope"

	"github.com/gin-gonic/gin"
)

// scopeResponse is the HTTP representation of the active execution scope.
// Environment is derived from the canonical provider; it is never persisted
// independently, preventing local/cloud state from drifting from the
// selected provider.
type scopeResponse struct {
	Success     bool        `json:"success"`
	Scope       model.Scope `json:"scope"`
	Environment string      `json:"environment"`
	Message     string      `json:"message,omitempty"`
}

// scopeOptionsResponse describes the selectable UI scope hierarchy.
//
// The concrete provider remains the value sent to PUT /api/v1/scope.
// "local" and "cloud" are grouping concepts, not executable providers.
type scopeOptionsResponse struct {
	Success bool                   `json:"success"`
	Options []scopeEnvironmentItem `json:"options"`
}

type scopeEnvironmentItem struct {
	Environment string          `json:"environment"`
	Providers   []scopeProvider `json:"providers"`
}

type scopeProvider struct {
	ID    string `json:"id"`
	Label string `json:"label"`
}

// RegisterScope exposes the durable orchestration scope API.
//
// Endpoints:
//
//	GET  /api/v1/scope
//	PUT  /api/v1/scope
//	GET  /api/v1/scope/options
//
// The selected provider is one of:
//
//	kubernetes, aws, azure, gcp
//
// Environment is derived:
//
//	docker/kubernetes/vm -> local
//	aws/azure/gcp         -> cloud
func RegisterScope(r *gin.Engine) {
	manager, err := scope.New()
	if err != nil {
		panic(err)
	}

	group := r.Group("/api/v1/scope")

	group.GET("", func(c *gin.Context) {
		state, err := manager.Get()
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"success": false,
				"error":   err.Error(),
			})
			return
		}

		provider := scope.Normalize(state.Provider)
		if !provider.Valid() {
			c.JSON(http.StatusInternalServerError, gin.H{
				"success": false,
				"error":   "persisted scope contains an unsupported provider",
			})
			return
		}

		c.JSON(http.StatusOK, scopeResponse{
			Success:     true,
			Scope:       state,
			Environment: provider.Environment(),
		})
	})

	group.GET("/options", func(c *gin.Context) {
		c.JSON(http.StatusOK, scopeOptionsResponse{
			Success: true,
			Options: []scopeEnvironmentItem{
				{
					Environment: "local",
					Providers: []scopeProvider{
						// Docker scope retired in the containerd edition (runshore-containerd-no-docker).
						{ID: string(model.ProviderKubernetes), Label: "Kubernetes"},
					},
				},
				{
					Environment: "cloud",
					Providers: []scopeProvider{
						{ID: string(model.ProviderAWS), Label: "AWS"},
						{ID: string(model.ProviderAzure), Label: "Azure"},
						{ID: string(model.ProviderGCP), Label: "GCP"},
					},
				},
			},
		})
	})

	group.PUT("", func(c *gin.Context) {
		var request model.ScopeUpdate

		if err := c.ShouldBindJSON(&request); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"error":   err.Error(),
			})
			return
		}

		request.Provider = strings.TrimSpace(strings.ToLower(request.Provider))

		if !scope.Valid(request.Provider) {
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"error":   "invalid provider: expected one of kubernetes, aws, azure, gcp (Docker is not part of the containerd edition)",
			})
			return
		}

		state, err := manager.Set(request.Provider)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"error":   err.Error(),
			})
			return
		}

		provider := scope.Normalize(state.Provider)

		c.JSON(http.StatusOK, scopeResponse{
			Success:     true,
			Scope:       state,
			Environment: provider.Environment(),
			Message:     "scope changed successfully",
		})
	})
}
