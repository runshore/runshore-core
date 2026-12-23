package catalog

// Supported database platforms.
var ValidPlatforms = map[string]bool{
	"postgres":  true,
	"mysql":     true,
	"mongodb":   true,
	"sybase":    true,
	"sqlserver": true,
}

// Supported observability integrations.
var ValidObservabilityTools = map[string]bool{
	"pmm":      true,
	"newrelic": true,
	"splunk":   true,
}

// Valid orchestrator deployment actions.
var ValidDeployActions = map[string]bool{
	"infrastructure": true,
	"kubernetes":     true,
	"storage":        true,
	"metrics":        true,

	"postgres": true,
	"mysql":    true,
	"mongodb":  true,
	"sybase":   true,

	"pmm":      true,
	"newrelic": true,
	"splunk":   true,

	"full": true,
}

// Valid orchestrator destroy actions.
var ValidDestroyActions = map[string]bool{
	"infrastructure": true,
	"kubernetes":     true,
	"storage":        true,

	"postgres": true,
	"mysql":    true,
	"sybase":   true,

	"pmm":      true,
	"newrelic": true,
	"splunk":   true,

	"full": true,
}
