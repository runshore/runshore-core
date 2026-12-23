package platform

// ValidPlatforms defines the supported database platforms.
var ValidPlatforms = map[string]bool{
	"postgres":  true,
	"mysql":     true,
	"mongodb":   true,
	"sybase":    true,
	"sqlserver": true,
}

// ValidObservabilityTools defines the supported observability integrations.
var ValidObservabilityTools = map[string]bool{
	"pmm":      true,
	"newrelic": true,
	"splunk":   true,
}

// ValidDeployActions defines the valid deployment actions.
var ValidDeployActions = map[string]bool{
	"infrastructure": true,
	"kubernetes":     true,
	"storage":        true,
	"metrics":        true,
	"postgres":       true,
	"mysql":          true,
	"mongodb":        true,
	"sybase":         true,
	"pmm":            true,
	"newrelic":       true,
	"splunk":         true,
	"full":           true,
}

// ValidRegisterActions defines the valid registration actions.
var ValidRegisterActions = map[string]bool{
	"postgres":  true,
	"mysql":     true,
	"mongodb":   true,
	"sybase":    true,
	"sqlserver": true,
	"pmm":       true,
	"newrelic":  true,
	"splunk":    true,
}

// ValidDestroyActions defines the valid destroy actions.
var ValidDestroyActions = map[string]bool{
	"infrastructure": true,
	"kubernetes":     true,
	"storage":        true,
	"postgres":       true,
	"mysql":          true,
	"mongodb":        true,
	"sybase":         true,
	"pmm":            true,
	"newrelic":       true,
	"splunk":         true,
	"full":           true,
}

// planStep represents a single execution step presented to the UI.
type planStep struct {
	Step        string `json:"step"`
	Conditional bool   `json:"conditional"`
	Status      string `json:"status,omitempty"`
	IfNeeded    string `json:"ifNeeded,omitempty"`
	Warning     string `json:"warning,omitempty"`
}

// executionPlan represents the deployment or destruction plan presented to
// the UI.
type executionPlan struct {
	Action           string     `json:"action"`
	Platform         string     `json:"platform"`
	Provider         string     `json:"provider"`
	Steps            []planStep `json:"steps"`
	Blocked          bool       `json:"blocked"`
	BlockedReason    string     `json:"blockedReason,omitempty"`
	RequiresApproval bool       `json:"requiresApproval"`
	// ClusterIdentifier is the real cluster name the frontend's typed
	// destructive-action confirmation should require, per provider
	// (matches cloudProvider.ClusterIdentifier in cloud_provider.go).
	// Confirmed live this session: the frontend previously hardcoded
	// "platform-eks-dev" (AWS's own old, now-stale identifier) as the
	// confirmation text for every provider, including Azure and GCP
	// destroys -- a real safety-confirmation bug, not just cosmetic.
	// Only set for destroy plans that actually require typed
	// confirmation (kubernetes/infrastructure); empty otherwise.
	ClusterIdentifier string `json:"clusterIdentifier,omitempty"`
}
