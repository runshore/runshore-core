package routes

import (
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strings"

	"database-assessment-platform/execution"
	"database-assessment-platform/model"
	"database-assessment-platform/platform"

	"github.com/gin-gonic/gin"
)

// RegisterEnvironmentControl registers lifecycle endpoints for the selected
// local execution environment.
//
// Environment lifecycle:
//
//   - deploy
//   - validate
//   - shutdown
//   - destroy
//
// Workload lifecycle is deliberately not handled here. Database and
// observability deployment remains under the existing platform routes.
func RegisterEnvironmentControl(r *gin.Engine) {

	environment := r.Group("/api/v1/environment")

	// runshore-platform-gate-v1: read-only "is this scope's platform up?" (platform_state.go).
	environment.GET("/state/:scope", platformStateHandler)

	environment.POST("/deploy/:scope", func(c *gin.Context) {
		runEnvironment("deploy", c.Param("scope"), c)
	})

	environment.POST("/validate/:scope", func(c *gin.Context) {
		runEnvironment("validate", c.Param("scope"), c)
	})

	environment.POST("/shutdown/:scope", func(c *gin.Context) {
		runEnvironment("shutdown", c.Param("scope"), c)
	})

	environment.POST("/destroy/:scope", func(c *gin.Context) {
		runEnvironment("destroy", c.Param("scope"), c)
	})

	// Cloud Audit: inventory the provider's platform resources.
	environment.POST("/resource-inventory/:scope", func(c *gin.Context) {
		runEnvironment("resource-inventory", c.Param("scope"), c)
	})

	// Cloud Audit: validate that cleanup has removed the intended resources.
	environment.POST("/cleanup-validation/:scope", func(c *gin.Context) {
		runEnvironment("cleanup-validation", c.Param("scope"), c)
	})

	// Legacy/local Verify route retained for compatibility. Cloud Verify maps
	// to Cleanup Validation until older clients have been retired.
	environment.POST("/verify/:scope", func(c *gin.Context) {
		runEnvironment("verify", c.Param("scope"), c)
	})

	// Repair a hung Docker engine (and bring minikube back). Local scopes only;
	// cloud scopes return "unsupported environment lifecycle action".
	environment.POST("/restart/:scope", func(c *gin.Context) {
		runEnvironment("restart", c.Param("scope"), c)
	})

	// FIX: previously there was no way for the frontend to check on an
	// environment action after the initial POST response. The UI showed
	// "Execution started." and then nothing -- no progress, no
	// success/failure confirmation -- forcing a manual `limactl list` (or
	// equivalent) to find out what actually happened. RunScriptAsync
	// already returns an execution_id and execution.GetExecution already
	// knows how to report live status + tailed log output for it (proven
	// working via the existing k8s assessment status route) -- this was
	// simply never exposed for environment actions. Same route shape and
	// handler as platform_kubernetes.go's
	// GET /assessment/status/:execution_id, applied here.
	environment.GET("/status/:execution_id", func(c *gin.Context) {
		execution.GetExecution(c.Param("execution_id"), c)
	})
}

func runEnvironment(action, scope string, c *gin.Context) {

	// Cloud scopes use the SAME orchestrator command as the Cluster
	// Infrastructure routes -- one source of truth for cloud lifecycle.
	switch cloud := strings.ToLower(strings.TrimSpace(scope)); cloud {
	case "aws", "azure", "gcp":
		runCloudEnvironment(action, cloud, c)
		return
	}

	provider, ok := normalizeEnvironmentProvider(scope)
	if !ok {
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"status":  "error",
			"error":   fmt.Sprintf("unsupported local environment scope: %s", scope),
		})
		return
	}

	script, err := environmentScript(provider, action)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"status":  "error",
			"error":   err.Error(),
		})
		return
	}

	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"status":  "error",
			"error":   fmt.Sprintf("unable to resolve repository root: %v", err),
		})
		return
	}

	absoluteScript := filepath.Join(repoRoot, filepath.FromSlash(script))

	info, err := os.Stat(absoluteScript)
	if err != nil {
		if os.IsNotExist(err) {
			c.JSON(http.StatusInternalServerError, gin.H{
				"success": false,
				"status":  "error",
				"error":   fmt.Sprintf("environment lifecycle script is missing: %s", script),
			})
			return
		}

		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"status":  "error",
			"error":   fmt.Sprintf("unable to inspect environment lifecycle script %s: %v", script, err),
		})
		return
	}

	if info.IsDir() {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"status":  "error",
			"error":   fmt.Sprintf("environment lifecycle path is a directory: %s", script),
		})
		return
	}

	if info.Mode()&0111 == 0 {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"status":  "error",
			"error":   fmt.Sprintf("environment lifecycle script is not executable: %s", script),
		})
		return
	}

	execution.RunScriptAsync(script, c)
}

func normalizeEnvironmentProvider(scope string) (model.Provider, bool) {

	provider := model.Provider(
		strings.ToLower(strings.TrimSpace(scope)),
	)

	if !provider.Valid() || !provider.IsLocal() {
		return "", false
	}

	return provider, true
}

func environmentScript(provider model.Provider, action string) (string, error) {

	var directory string

	switch provider {
	case model.ProviderDocker:
		directory = "platform/local/docker"

	case model.ProviderKubernetes:
		directory = localKubernetesDirectory(runtime.GOOS)

	default:
		return "", fmt.Errorf("environment provider %q is not supported", provider)
	}

	switch action {
	case "deploy", "validate", "shutdown", "destroy", "restart", "verify":
		return filepath.ToSlash(filepath.Join(directory, action+".sh")), nil

	default:
		return "", fmt.Errorf("unsupported environment lifecycle action: %q", action)
	}
}

// runCloudEnvironment maps the environment lifecycle buttons onto the cloud
// orchestrators. deploy/destroy use the "kubernetes" target, exactly as the
// Cluster Infrastructure controls do.
func runCloudEnvironment(action, providerKey string, c *gin.Context) {
	// Cloud Audit operations are read-only and do not require the platform
	// cluster to be deployed. The provider scripts remain the source of truth.
	if action == "resource-inventory" || action == "cleanup-validation" || action == "verify" {
		if providerKey != "aws" && providerKey != "azure" && providerKey != "gcp" {
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"status":  "error",
				"error":   fmt.Sprintf("Cloud Audit is not supported for provider %q", providerKey),
			})
			return
		}

		script := fmt.Sprintf("platform/cloud/%s/validation/check_clean.sh", providerKey)
		if action == "resource-inventory" {
			script = fmt.Sprintf("platform/cloud/%s/costing/check_resource.sh", providerKey)
		}
		execution.RunScriptAsync(script, c)
		return
	}

	target := ""

	switch action {
	case "deploy", "destroy":
		target = "kubernetes"
	case "validate":
	case "shutdown":
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"status":  "error",
			"error":   "shutdown is not supported for cloud scopes; use DESTROY to remove cloud infrastructure",
		})
		return
	default:
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"status":  "error",
			"error":   fmt.Sprintf("unsupported environment lifecycle action: %q", action),
		})
		return
	}

	command, err := platform.OrchestratorCommand(providerKey, action, target)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"status":  "error",
			"error":   err.Error(),
		})
		return
	}

	execution.RunScriptAsync(command, c)
}

// localKubernetesDirectory: the local Kubernetes scope is minikube on macOS and
// k3s (containerd) on Linux / WSL 2 -- same actions, same contract.
func localKubernetesDirectory(goos string) string {
	if goos == "linux" {
		return "platform/local/k3s"
	}
	return "platform/local/minikube"
}
