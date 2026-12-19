package model

// Scope represents the active orchestration scope selected by the UI.
// Scope is durable and survives deployments, registrations and resets.
type Scope struct {
	Provider string `json:"provider"`
	Updated  string `json:"updated"`
}

// ScopeUpdate is the payload accepted by the REST API when changing scope.
type ScopeUpdate struct {
	Provider string `json:"provider" binding:"required"`
}

// ScopeResponse is returned by GET /api/v1/scope.
type ScopeResponse struct {
	Success bool   `json:"success"`
	Scope   Scope  `json:"scope"`
	Message string `json:"message,omitempty"`
}
