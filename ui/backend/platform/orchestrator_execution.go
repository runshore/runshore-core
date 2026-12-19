package platform

import (
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

func requestedCloudProvider(c *gin.Context) string {
	provider := strings.ToLower(strings.TrimSpace(c.Query("provider")))
	if provider != "" {
		return provider
	}
	repoRoot, err := execution.RepositoryRoot()
	if err == nil {
		return resolveCloudProvider(repoRoot)
	}
	return "aws"
}

func executableOrchestrator(providerKey, action string) (cloudProvider, string, error) {
	cp, ok := cloudProviders[providerKey]
	if !ok {
		return cloudProvider{}, "", fmt.Errorf("unknown cloud provider: %q", providerKey)
	}
	if !cp.Implemented {
		return cloudProvider{}, "", fmt.Errorf("cloud provider %q is not implemented", providerKey)
	}
	var script string
	switch action {
	case "deploy":
		script = cp.DeployOrchestrator
	case "validate":
		script = cp.ValidateOrchestrator
	case "destroy":
		script = cp.DestroyOrchestrator
	default:
		return cloudProvider{}, "", fmt.Errorf("unsupported orchestrator action: %q", action)
	}
	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		return cloudProvider{}, "", err
	}
	absolute := filepath.Join(repoRoot, filepath.Clean(script))
	info, err := os.Stat(absolute)
	if err != nil {
		if os.IsNotExist(err) {
			return cloudProvider{}, "", fmt.Errorf("%s orchestrator is missing: %s", cp.Name, script)
		}
		return cloudProvider{}, "", err
	}
	if info.IsDir() {
		return cloudProvider{}, "", fmt.Errorf("%s orchestrator is not a file: %s", cp.Name, script)
	}
	return cp, script, nil
}

// DeployHandler handles:
// POST /api/v1/orchestrator/deploy/:platform?provider=aws|azure|gcp
//
// Confirmed live this second time: this reverted to execution.RunScript
// (synchronous, blocks the HTTP connection for the whole run) despite
// being fixed to RunScriptAsync earlier in the same session. A real EKS
// deploy genuinely takes 8-10+ minutes; holding one HTTP connection open
// that entire time is exactly what caused "log came at the end" (nothing
// streams until the single blocking call finally returns) and the
// separate "Unable to reach Go backend route" transient failures. The
// frontend (usePipeline.js's executeDirectTask) already correctly
// handles the data.execution_id response shape and polls via the
// existing, already-generic /assessment/status/:execution_id route
// (execution.GetExecution works for any execution_id regardless of
// which RunScriptAsync call created it) — no frontend change needed,
// only this handler's execution path.
func DeployHandler(c *gin.Context) {
	target := strings.ToLower(strings.TrimSpace(c.Param("platform")))
	if !validDeployActions[target] {
		c.JSON(http.StatusBadRequest, gin.H{
			"status": "error",
			"error":  fmt.Sprintf("invalid deploy platform action: %q", target),
		})
		return
	}
	providerKey := requestedCloudProvider(c)
	cp, script, err := executableOrchestrator(providerKey, "deploy")
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"status": "error", "error": err.Error()})
		return
	}
	command := fmt.Sprintf("%s %s", script, target)
	execution.RunScriptAsync(command, c)
	_ = cp
}

// ValidateHandler handles:
// POST /api/v1/orchestrator/validate?provider=aws|azure|gcp
func ValidateHandler(c *gin.Context) {
	providerKey := requestedCloudProvider(c)
	_, script, err := executableOrchestrator(providerKey, "validate")
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"status": "error", "error": err.Error()})
		return
	}
	execution.RunScriptAsync(script, c)
}

// DestroyHandler handles:
// POST /api/v1/orchestrator/destroy/:platform?provider=aws|azure|gcp
func DestroyHandler(c *gin.Context) {
	target := strings.ToLower(strings.TrimSpace(c.Param("platform")))
	if !validDestroyActions[target] {
		c.JSON(http.StatusBadRequest, gin.H{
			"status": "error",
			"error":  fmt.Sprintf("invalid destroy platform action: %q", target),
		})
		return
	}
	providerKey := requestedCloudProvider(c)
	_, script, err := executableOrchestrator(providerKey, "destroy")
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"status": "error", "error": err.Error()})
		return
	}
	command := fmt.Sprintf("%s %s", script, target)
	// dbplat-destroy-unregisters-first: registered databases are unregistered first
	if ObservabilityDestroyCommand != nil {
		var msg string
		if command, msg = ObservabilityDestroyCommand(target, providerKey, command); msg != "" {
			c.JSON(http.StatusOK, gin.H{"success": false, "status": "error", "output": msg})
			return
		}
	}
	execution.RunScriptAsync(command, c)
}
