package routes

import (
	"fmt"
	"net/http"
	"strings"

	"database-assessment-platform/execution"
	"github.com/gin-gonic/gin"
)

// RegisterPlatformDocker registers Docker-scope lifecycle and assessment
// endpoints.
//
// Database lifecycle:
//
//	db-platform/<platform>/deploy/docker/{deploy,validate,destroy}.sh
//
// Observability lifecycle:
//
//	observability/<tool>/deploy/docker/{deploy,validate,destroy}.sh
//
// Assessment scripts are explicitly registered after their Docker
// implementations have been validated end-to-end.
//
// CHANGED (this session): every execution.RunScript call in this file
// switched to execution.RunScriptAsync -- same fix already applied to
// platform_kubernetes.go, and for the identical reason. Docker-scope
// deploy/validate/destroy/assessment operations were still using the
// synchronous, connection-held-open-with-zero-bytes-flowing path;
// confirmed live that a genuinely long-running Docker operation (e.g. a
// Postgres/MySQL PITR assessment, several minutes end to end) produced
// exactly the same "nothing streams until the very end" UI behavior
// Kubernetes scope had before its own fix. execution.RunScriptAsync,
// execution.GetExecution, and the generic /api/v1/executions/:id/status
// polling route are already scope-agnostic -- they only need an
// execution_id, never route-specific -- so this required no changes
// anywhere else: not runner.go, not usePipeline.js (executeDirectTask
// already branches generically on data.execution_id and calls
// pollUntilComplete regardless of which route produced it), not
// platformApi.js (pollExecutionStatus already points at the shared
// generic route, not a Kubernetes-specific one).
func RegisterPlatformDocker(r *gin.Engine) {
	docker := r.Group("/api/v1/platforms/docker")

	docker.POST("/deploy/:platform", func(c *gin.Context) {
		runPlatformDocker("deploy", c.Param("platform"), c)
	})

	docker.POST("/validate/:platform", func(c *gin.Context) {
		runPlatformDocker("validate", c.Param("platform"), c)
	})

	docker.POST("/destroy/:platform", func(c *gin.Context) {
		runPlatformDocker("destroy", c.Param("platform"), c)
	})

	docker.POST("/assessment/:platform", func(c *gin.Context) {
		runPlatformDockerAssessment(c.Param("platform"), c)
	})

	// Docker/default-runtime assessment endpoint currently used by the
	// frontend proxy.
	r.POST("/api/v1/platforms/assessment/:platform", func(c *gin.Context) {
		runPlatformDockerAssessment(c.Param("platform"), c)
	})
}

// supportedDockerPlatforms contains database platforms with confirmed
// conventional Docker lifecycle scripts.
var supportedDockerPlatforms = map[string]struct{}{
	"postgres": {},
	"mysql":    {},
	"mongodb":  {},
	"sybase":   {},
}

// supportedDockerObservability contains observability platforms with confirmed
// conventional Docker lifecycle scripts under:
//
//	observability/<tool>/deploy/docker/{deploy,validate,destroy}.sh
var supportedDockerObservability = map[string]struct{}{
	"pmm":      {},
	"newrelic": {},
	"splunk":   {},
}

// supportedDockerAssessmentPlatforms contains Docker assessments that have
// been validated end-to-end.
//
// Sybase Docker PITR has been proven PASS and writes evidence under:
//
//	db-platform/sybase/runtime/evidence/docker/
//
// postgres added after a real, full run of
// db-platform/postgres/assessment/docker/run_assessment.sh (seed -> full
// backup -> PITR marker -> logical failure injection -> restore -> PITR
// replay -> validation) completed with ASSESSMENT RESULT : PASS.
//
// mysql added after a real, full run of
// db-platform/mysql/assessment/docker/run_assessment.sh (same
// seed -> backup -> PITR marker -> logical failure injection -> restore ->
// PITR replay -> validation shape) completed with ASSESSMENT RESULT : PASS.
var supportedDockerAssessmentPlatforms = map[string]string{
	"sybase":   "db-platform/sybase/assessment/docker/run_assessment.sh",
	"postgres": "db-platform/postgres/assessment/docker/run_assessment.sh",
	"mysql":    "db-platform/mysql/assessment/docker/run_assessment.sh",
	"mongodb":  "db-platform/mongodb/assessment/docker/run_assessment.sh",
}

func runPlatformDocker(action, target string, c *gin.Context) {
	target = strings.ToLower(strings.TrimSpace(target))
	action = strings.ToLower(strings.TrimSpace(action))

	switch action {
	case "deploy", "validate", "destroy":
	default:
		c.JSON(http.StatusBadRequest, gin.H{
			"success": false,
			"output": fmt.Sprintf(
				"Unsupported Docker lifecycle action %q.",
				action,
			),
		})
		return
	}

	// Database lifecycle.
	if _, ok := supportedDockerPlatforms[target]; ok {
		scriptPath := fmt.Sprintf(
			"db-platform/%s/deploy/docker/%s.sh",
			target,
			action,
		)

		// CHANGED (this session): was execution.RunScript (synchronous) --
		// see the comment on RegisterPlatformDocker above for why.
		execution.RunScriptAsync("bash "+scriptPath, c)
		return
	}

	// Observability lifecycle.
	if _, ok := supportedDockerObservability[target]; ok {
		scriptPath := fmt.Sprintf(
			"observability/%s/deploy/docker/%s.sh",
			target,
			action,
		)

		// CHANGED (this session): was execution.RunScript (synchronous) --
		// see the comment on RegisterPlatformDocker above for why.
		command := "bash " + scriptPath
		// dbplat-destroy-unregisters-first: registered databases are unregistered first
		if action == "destroy" {
			var msg string
			if command, msg = observabilityDestroyCommand(target, "docker", command); msg != "" {
				c.JSON(http.StatusOK, gin.H{"success": false, "status": "error", "output": msg})
				return
			}
		}
		execution.RunScriptAsync(command, c)
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"success": false,
		"output": fmt.Sprintf(
			"[NOT IMPLEMENTED] There is no Docker %s implementation wired for %q.",
			action,
			target,
		),
	})
}

func runPlatformDockerAssessment(target string, c *gin.Context) {
	target = strings.ToLower(strings.TrimSpace(target))

	scriptPath, ok := supportedDockerAssessmentPlatforms[target]
	if !ok {
		c.JSON(http.StatusOK, gin.H{
			"success": false,
			"output": fmt.Sprintf(
				"[NOT IMPLEMENTED] There is no confirmed Docker assessment script wired for %q yet.",
				target,
			),
		})
		return
	}

	// Do not os.Stat() the relative path here.
	//
	// The backend process normally starts from ui/backend, whereas
	// execution.RunScriptAsync deliberately executes commands from the
	// discovered repository root. RunScriptAsync therefore owns path
	// resolution and execution.
	//
	// CHANGED (this session): was execution.RunScript (synchronous) --
	// assessments are exactly the long-running case this whole fix is
	// for; see the comment on RegisterPlatformDocker above.
	execution.RunScriptAsync("bash "+scriptPath, c)
}
