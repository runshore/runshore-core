package routes

import (
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"

	"database-assessment-platform/execution"
	"database-assessment-platform/scope"

	"github.com/gin-gonic/gin"
)

// RegisterPlatformKubernetes registers Kubernetes-scope lifecycle endpoints.
//
// Database lifecycle support is discovered from the repository contract:
//
//	db-platform/<platform>/deploy/kubernetes/deploy.sh
//	db-platform/<platform>/deploy/kubernetes/validate.sh
//	db-platform/<platform>/deploy/kubernetes/destroy.sh
//
// Database platforms are therefore not maintained in a hardcoded allow-list.
// If the requested lifecycle script exists beneath the repository root, the
// platform supports that Kubernetes lifecycle operation.
//
// Assessment scripts remain explicitly mapped because backup/PITR assessment
// implementations are database-specific.
//
// Observability scripts remain explicitly mapped because observability tools
// live outside db-platform.
//
// Assessments run via execution.RunScriptAsync, not execution.RunScript.
// Confirmed live: a real MySQL Kubernetes PITR assessment (real backup,
// binlog/PITR processing, a destructive in-place restore, full Galera
// restart/resync, then validation) genuinely takes several minutes, and
// execution.RunScript holds the HTTP request open with zero bytes flowing
// for the entire duration -- runner.go's own comment on RunScript already
// says long-running assessments should use RunScriptAsync instead, but
// nothing here was actually doing so, and no route existed yet to poll an
// async execution's status.
//
// UPDATE (this session): Observability deploy/validate/destroy switched
// from execution.RunScript to execution.RunScriptAsync -- confirmed live
// that PMM's own deploy.sh alone (metrics-server rollout wait, CNPG
// registration sub-script, etc.) genuinely runs multiple minutes, and the
// synchronous path held the connection open with zero output the entire
// time ("[DAEMON] Attaching stream..." then nothing until the whole log
// appeared at once on completion).
//
// UPDATE (this session, continued): Database deploy/validate/destroy now
// switched to execution.RunScriptAsync too, for the exact same reason --
// no longer "intentionally left synchronous". CONFIRMED live via
// go-core.log: a real MongoDB PSMDB deploy (operator rollout, Helm
// install, waiting for 3 replica members, readiness polling) took 5m20s
// end to end and ended in "Error #01: write tcp [::1]:8080->...: write:
// broken pipe" -- the connection was dropped from the client side (browser
// tab or the Vite dev proxy sitting in front of it) well before
// proxy.js's own 20-minute fetch timeout, because nothing about a
// synchronous, zero-bytes-for-5+-minutes connection is distinguishable
// from a dead one to anything sitting in between. The Go backend itself
// kept running the script to completion regardless -- the pods came up
// successfully -- but the UI had no way to know that, and reported a
// false failure. Per project consistency/idempotency convention: reuses
// the exact same async mechanism already proven here for assessments,
// observability, and in orchestrator_execution.go for cloud
// deploy/destroy. The frontend needed NO change for this -- same
// reasoning as the observability fix: usePipeline.js's executeDirectTask
// already branches generically on data.execution_id and polls via
// pollUntilComplete regardless of which action produced it.
func RegisterPlatformKubernetes(r *gin.Engine) {
	k8s := r.Group("/api/v1/platforms/kubernetes")

	k8s.POST("/deploy/:platform", func(c *gin.Context) {
		scope, err := resolveScopeParam(c)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "output": err.Error()})
			return
		}
		runPlatformKubernetes("deploy", c.Param("platform"), scope, c)
	})

	k8s.POST("/validate/:platform", func(c *gin.Context) {
		scope, err := resolveScopeParam(c)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "output": err.Error()})
			return
		}
		runPlatformKubernetes("validate", c.Param("platform"), scope, c)
	})

	k8s.POST("/destroy/:platform", func(c *gin.Context) {
		scope, err := resolveScopeParam(c)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "output": err.Error()})
			return
		}
		runPlatformKubernetes("destroy", c.Param("platform"), scope, c)
	})

	k8s.POST("/assessment/:platform", func(c *gin.Context) {
		scope, err := resolveScopeParam(c)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "output": err.Error()})
			return
		}
		startPlatformKubernetesAssessment(c.Param("platform"), scope, c)
	})

	k8s.GET("/assessment/status/:execution_id", func(c *gin.Context) {
		execution.GetExecution(c.Param("execution_id"), c)
	})

	k8s.POST("/failover/:platform", func(c *gin.Context) {
		scope, err := resolveScopeParam(c)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "output": err.Error()})
			return
		}
		startPlatformKubernetesFailover(c.Param("platform"), scope, c)
	})

	k8s.POST("/recover/:platform", func(c *gin.Context) {
		scope, err := resolveScopeParam(c)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "output": err.Error()})
			return
		}
		startPlatformKubernetesRecover(c.Param("platform"), scope, c)
	})

	k8s.POST("/replication/deploy/:platform", func(c *gin.Context) {
		scope, err := resolveScopeParam(c)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "output": err.Error()})
			return
		}
		startPlatformKubernetesReplication("deploy", c.Param("platform"), scope, c)
	})

	k8s.POST("/replication/destroy/:platform", func(c *gin.Context) {
		scope, err := resolveScopeParam(c)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "output": err.Error()})
			return
		}
		startPlatformKubernetesReplication("destroy", c.Param("platform"), scope, c)
	})
}

// validKubernetesScopes whitelists every scope value this route group
// will accept. Deliberately does NOT include "docker" -- that scope has
// its own separate route group (platform_docker.go). Any value outside
// this set is rejected before it ever reaches a shell command string.
var validKubernetesScopes = map[string]bool{
	"kubernetes": true,
	"aws":        true,
	"azure":      true,
	"gcp":        true,
}

// resolveScopeParam reads ?scope= from the query string, defaults to
// "kubernetes" if absent (backward-compatible with any caller not yet
// updated to send it explicitly), and rejects anything not in
// validKubernetesScopes -- this value gets interpolated into a shell
// command string below, so it must be whitelisted, not merely
// sanitized.
func resolveScopeParam(c *gin.Context) (string, error) {
	scopeValue := strings.ToLower(strings.TrimSpace(c.Query("scope")))

	if scopeValue == "" {
		// Default to "kubernetes". Honour the persisted scope only when it is
		// itself a Kubernetes-family scope (aws/azure/gcp); a persisted
		// "docker" belongs to the Docker route group and must not leak here.
		scopeValue = "kubernetes"

		if manager, err := scope.New(); err == nil {
			if current, err := manager.Get(); err == nil {
				persisted := strings.ToLower(strings.TrimSpace(current.Provider))
				if validKubernetesScopes[persisted] {
					scopeValue = persisted
				}
			}
		}
	}

	if !validKubernetesScopes[scopeValue] {
		return "", fmt.Errorf(
			"invalid scope %q -- must be one of: kubernetes, aws, azure, gcp",
			scopeValue,
		)
	}

	return scopeValue, nil
}

// withScopeEnv prefixes a repository-relative script path with an inline
// SCOPE=<value> bash env-var assignment, so the executed script (and
// anything it sources, e.g. shared/env/resolve_scope.sh) sees SCOPE in
// its own environment. scope must already be whitelist-validated by the
// caller (resolveScopeParam) before reaching here -- this function does
// not itself sanitize, since command-string interpolation of an
// unvalidated value would be a shell-injection risk.
func withScopeEnv(scope, scriptPath string) string {
	return fmt.Sprintf("SCOPE=%s %s", scope, scriptPath)
}

// supportedKubernetesAssessmentPlatforms contains confirmed Kubernetes
// assessment implementations.
//
// Assessments deliberately remain explicit because each database uses a
// different backup/PITR mechanism.
//
// IMPORTANT:
// MySQL now points at the real Kubernetes PITR implementation --
// db-platform/mysql/pitr/kubernetes/run_pitr_demo.sh -- confirmed working
// end to end this session via multiple real, complete runs (backup, PITR
// marker, deterministic recovery-target boundary, post-marker activity,
// in-place restore, PITR replay, per-order validation, evidence-writing).
var supportedKubernetesAssessmentPlatforms = map[string]string{
	"postgres": "db-platform/postgres/pitr/kubernetes/run_pitr_demo.sh",
	"mysql":    "db-platform/mysql/pitr/kubernetes/run_pitr_demo.sh",
	"mongodb":  "db-platform/mongodb/pitr/kubernetes/run_pitr_demo.sh",
	"sybase":   "db-platform/sybase/assessment/kubernetes/run_assessment.sh",
}

// supportedKubernetesObservabilityScripts contains confirmed Kubernetes
// observability lifecycle implementations.
//
// These cannot use the database lifecycle convention because observability
// tools live outside db-platform.
var supportedKubernetesObservabilityScripts = map[string]string{
	"newrelic:deploy":   "observability/newrelic/deploy/kubernetes/deploy.sh",
	"newrelic:validate": "observability/newrelic/deploy/kubernetes/validate.sh",
	"newrelic:destroy":  "observability/newrelic/deploy/kubernetes/destroy.sh",

	"pmm:deploy":   "observability/pmm/deploy/kubernetes/deploy_pmm_stack.kubernetes.sh",
	"pmm:validate": "observability/pmm/deploy/kubernetes/validate.sh",
	"pmm:destroy":  "observability/pmm/deploy/kubernetes/destroy.sh",

	"splunk:deploy":   "observability/splunk/deploy/kubernetes/deploy.sh",
	"splunk:validate": "observability/splunk/deploy/kubernetes/validate.sh",
	"splunk:destroy":  "observability/splunk/deploy/kubernetes/destroy.sh",
}

// safePlatformName prevents path traversal or arbitrary filesystem paths from
// being supplied through the platform URL parameter.
var safePlatformName = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]*$`)

// startPlatformKubernetesAssessment starts an explicitly registered
// Kubernetes assessment asynchronously and returns an execution_id the
// caller polls via GET /assessment/status/:execution_id.
func startPlatformKubernetesAssessment(target, scope string, c *gin.Context) {
	target = normalizeKubernetesTarget(target)

	if !safePlatformName.MatchString(target) {
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"output":  fmt.Sprintf("Invalid Kubernetes platform name %q.", target),
		})
		return
	}

	scriptPath, ok := supportedKubernetesAssessmentPlatforms[target]
	if !ok {
		c.JSON(http.StatusOK, gin.H{
			"success": false,
			"output": fmt.Sprintf(
				"[NOT IMPLEMENTED] There is no confirmed Kubernetes assessment script for %q yet.",
				target,
			),
		})
		return
	}

	exists, err := repositoryScriptExists(scriptPath)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"error":   err.Error(),
		})
		return
	}

	if !exists {
		c.JSON(http.StatusOK, gin.H{
			"success": false,
			"output": fmt.Sprintf(
				"[NOT IMPLEMENTED] Kubernetes assessment for %q is registered, but the script is missing: %s",
				target,
				scriptPath,
			),
		})
		return
	}

	execution.RunScriptAsync(withScopeEnv(scope, scriptPath), c)
}

// startPlatformKubernetesReplication starts the database-specific
// Kubernetes replication operation asynchronously.
//
// MySQL provides asynchronous replica deployment and destruction.
// PostgreSQL provides CNPG WAL replication validation through its
// Kubernetes replication script. PostgreSQL replica destruction is
// deliberately not implemented because there is no PostgreSQL replica
// teardown operation in the assessment platform.
func startPlatformKubernetesReplication(action, target, scopeValue string, c *gin.Context) {
	target = normalizeKubernetesTarget(target)

	// every validated Kubernetes scope (kubernetes, aws, azure, gcp) -- cloud
	// clusters are Kubernetes; the replication scripts are plain kubectl.
	var scriptPath string

	switch target {
	case "mysql":
		switch action {
		case "deploy":
			scriptPath = "db-platform/mysql/replication/kubernetes/run_replication.sh"
		case "destroy":
			scriptPath = "db-platform/mysql/replication/kubernetes/teardown_replication.sh"
		default:
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"output":  fmt.Sprintf("Unsupported MySQL replication action %q.", action),
			})
			return
		}

	case "mongodb":
		switch action {
		case "deploy":
			scriptPath = "db-platform/mongodb/replication/kubernetes/run_replication.sh"
		case "destroy":
			scriptPath = "db-platform/mongodb/replication/kubernetes/teardown_replication.sh"
		default:
			c.JSON(http.StatusBadRequest, gin.H{
				"success": false,
				"output":  fmt.Sprintf("Unsupported MongoDB replication action %q.", action),
			})
			return
		}

	case "postgres":
		if action != "deploy" {
			c.JSON(http.StatusOK, gin.H{
				"success": false,
				"output":  "[NOT IMPLEMENTED] PostgreSQL replica destruction is not implemented.",
			})
			return
		}

		scriptPath = "db-platform/postgres/replication/kubernetes/run_replication.sh"

	default:
		c.JSON(http.StatusOK, gin.H{
			"success": false,
			"output": fmt.Sprintf(
				"[NOT IMPLEMENTED] Asynchronous replication is currently implemented for MySQL and PostgreSQL, not %q.",
				target,
			),
		})
		return
	}

	exists, err := repositoryScriptExists(scriptPath)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"error":   err.Error(),
		})
		return
	}

	if !exists {
		c.JSON(http.StatusOK, gin.H{
			"success": false,
			"output": fmt.Sprintf(
				"[NOT IMPLEMENTED] Kubernetes replication script is missing: %s",
				scriptPath,
			),
		})
		return
	}

	execution.RunScriptAsync(withScopeEnv(scopeValue, scriptPath), c)
}

// startPlatformKubernetesFailover starts the database-specific Kubernetes
// HA/failover operation asynchronously.
func startPlatformKubernetesFailover(target, scope string, c *gin.Context) {
	target = normalizeKubernetesTarget(target)

	scriptPath := ""

	switch target {
	case "mysql":
		scriptPath = "db-platform/mysql/failover/kubernetes/run_failover.sh"

	case "postgres":
		scriptPath = "db-platform/postgres/failover/kubernetes/run_failover.sh"

	case "mongodb":
		scriptPath = "db-platform/mongodb/failover/kubernetes/run_failover.sh"

	default:
		c.JSON(http.StatusOK, gin.H{
			"success": false,
			"output": fmt.Sprintf(
				"[NOT IMPLEMENTED] Kubernetes failover is currently implemented for MySQL, PostgreSQL, and MongoDB, not %q.",
				target,
			),
		})
		return
	}

	exists, err := repositoryScriptExists(scriptPath)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"error":   err.Error(),
		})
		return
	}

	if !exists {
		c.JSON(http.StatusOK, gin.H{
			"success": false,
			"output": fmt.Sprintf(
				"[NOT IMPLEMENTED] MySQL Kubernetes failover script is missing: %s",
				scriptPath,
			),
		})
		return
	}

	execution.RunScriptAsync(withScopeEnv(scope, scriptPath), c)
}

// startPlatformKubernetesRecover recovers a database cluster after a FULL
// cluster crash (e.g. all nodes stopped when minikube was shut down).
// Currently implemented for MySQL (PXC): the script bootstraps the node with
// the highest seqno and verifies Galera health. It refuses if any node is
// still running.
func startPlatformKubernetesRecover(target, scope string, c *gin.Context) {
	target = normalizeKubernetesTarget(target)

	scriptPath := ""

	switch target {
	case "mysql":
		scriptPath = "db-platform/mysql/deploy/kubernetes/recover_cluster.sh"
	case "postgres", "postgresql":
		scriptPath = "db-platform/postgres/deploy/kubernetes/recover_cluster.sh"
	case "mongodb", "mongo":
		scriptPath = "db-platform/mongodb/deploy/kubernetes/recover_cluster.sh"
	case "sybase":
		scriptPath = "db-platform/sybase/deploy/kubernetes/recover_cluster.sh"

	default:
		c.JSON(http.StatusOK, gin.H{
			"success": false,
			"output": fmt.Sprintf(
				"[NOT IMPLEMENTED] Kubernetes cluster recovery is not available for %q.",
				target,
			),
		})
		return
	}

	exists, err := repositoryScriptExists(scriptPath)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"error":   err.Error(),
		})
		return
	}

	if !exists {
		c.JSON(http.StatusOK, gin.H{
			"success": false,
			"output": fmt.Sprintf(
				"[NOT IMPLEMENTED] Kubernetes recovery script is missing: %s",
				scriptPath,
			),
		})
		return
	}

	execution.RunScriptAsync(withScopeEnv(scope, scriptPath), c)
}

// runPlatformKubernetes executes database or observability Kubernetes
// lifecycle operations.
func runPlatformKubernetes(action, target, scope string, c *gin.Context) {
	action = strings.ToLower(strings.TrimSpace(action))
	target = normalizeKubernetesTarget(target)

	if !safePlatformName.MatchString(target) {
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"output":  fmt.Sprintf("Invalid Kubernetes platform name %q.", target),
		})
		return
	}

	switch action {
	case "deploy", "validate", "destroy":
	default:
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"output":  fmt.Sprintf("Unsupported Kubernetes lifecycle action %q.", action),
		})
		return
	}

	// Observability platforms have their own repository root and therefore
	// require explicit routing.
	if scriptPath, ok := supportedKubernetesObservabilityScripts[target+":"+action]; ok {
		exists, err := repositoryScriptExists(scriptPath)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"success": false,
				"error":   err.Error(),
			})
			return
		}

		if !exists {
			c.JSON(http.StatusOK, gin.H{
				"success": false,
				"output": fmt.Sprintf(
					"[NOT IMPLEMENTED] Kubernetes %s for %q is registered, but the script is missing: %s",
					action,
					target,
					scriptPath,
				),
			})
			return
		}

		command := withScopeEnv(scope, scriptPath)
		// dbplat-destroy-unregisters-first: registered databases are unregistered first
		if action == "destroy" {
			var msg string
			if command, msg = observabilityDestroyCommand(target, scope, command); msg != "" {
				c.JSON(http.StatusOK, gin.H{"success": false, "status": "error", "output": msg})
				return
			}
		}
		execution.RunScriptAsync(command, c)
		return
	}

	// Database lifecycle scripts follow the repository convention and are
	// therefore discovered rather than hardcoded.
	scriptPath := filepath.Join(
		"db-platform",
		target,
		"deploy",
		"kubernetes",
		action+".sh",
	)

	exists, err := repositoryScriptExists(scriptPath)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"success": false,
			"error":   err.Error(),
		})
		return
	}

	if !exists {
		c.JSON(http.StatusOK, gin.H{
			"success": false,
			"output": fmt.Sprintf(
				"[NOT IMPLEMENTED] There is no Kubernetes %s script for %q: %s",
				action,
				target,
				scriptPath,
			),
		})
		return
	}

	// CHANGED (this session): was execution.RunScript (synchronous) --
	// see the long comment on RegisterPlatformKubernetes above for the
	// confirmed 5m20s MongoDB deploy / broken-pipe evidence that made
	// this the same class of bug already fixed for observability.
	execution.RunScriptAsync(withScopeEnv(scope, scriptPath), c)
}

// normalizeKubernetesTarget converts UI/database aliases to their canonical
// repository platform names.
func normalizeKubernetesTarget(target string) string {
	target = strings.ToLower(strings.TrimSpace(target))

	switch target {
	case "postgresql":
		return "postgres"

	case "mysql":
		return "mysql"

	case "mongo":
		return "mongodb"

	default:
		return target
	}
}

// repositoryScriptExists validates a repository-relative script path.
//
// Repository-relative paths must be resolved against execution.RepositoryRoot,
// not the backend process working directory.
//
// The backend may be launched from:
//
//	<repository-root>
//
// or:
//
//	<repository-root>/ui/backend
//
// filepath.Abs() alone would resolve a relative script against whichever
// directory happened to launch the backend. That caused valid scripts such as:
//
//	db-platform/mysql/deploy/kubernetes/deploy.sh
//
// to be incorrectly checked as:
//
//	ui/backend/db-platform/mysql/deploy/kubernetes/deploy.sh
//
// execution.RunScript already executes commands from execution.RepositoryRoot.
// Using the same root here gives validation and execution one consistent
// repository path contract.
func repositoryScriptExists(scriptPath string) (bool, error) {
	if strings.TrimSpace(scriptPath) == "" {
		return false, fmt.Errorf("empty script path")
	}

	if filepath.IsAbs(scriptPath) {
		return false, fmt.Errorf(
			"repository script path must be relative: %s",
			scriptPath,
		)
	}

	cleanPath := filepath.Clean(scriptPath)

	if cleanPath == "." ||
		cleanPath == ".." ||
		strings.HasPrefix(cleanPath, ".."+string(filepath.Separator)) {
		return false, fmt.Errorf(
			"repository script path escapes repository: %s",
			scriptPath,
		)
	}

	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		return false, fmt.Errorf(
			"resolve repository root: %w",
			err,
		)
	}

	absPath := filepath.Join(repoRoot, cleanPath)

	info, err := os.Stat(absPath)
	if err != nil {
		if os.IsNotExist(err) {
			return false, nil
		}

		return false, fmt.Errorf(
			"stat repository script %s: %w",
			scriptPath,
			err,
		)
	}

	if info.IsDir() {
		return false, nil
	}

	return true, nil
}
