package routes

import (
	"net/http"
	"strings"

	"database-assessment-platform/lifecycle"
	"database-assessment-platform/platform"

	"github.com/gin-gonic/gin"
)

// RegisterRegistration wires observability registration lifecycle endpoints.
//
// Docker:
//
//	/api/v1/registration/register/:database/:tool
//	/api/v1/registration/unregister/:database/:tool
//	/api/v1/registration/validate/:database/:tool
//
// Kubernetes:
//
//	/api/v1/registration/register/:database/:tool/kubernetes
//	/api/v1/registration/unregister/:database/:tool/kubernetes
//	/api/v1/registration/validate/:database/:tool/kubernetes
//
// Kubernetes mappings are intentionally explicit. Registration implementations
// are not uniformly named across all database/tool combinations, so a generic
// path would claim support for combinations that may not exist.
//
// EKS uses the Kubernetes registration lifecycle because registration is
// performed against the active Kubernetes API context. Scope/context selection
// is handled outside this route.
func RegisterRegistration(r *gin.Engine) {
	reg := r.Group("/api/v1/registration")

	///////////////////////////////////////////////////////////////////////////
	// Docker register
	///////////////////////////////////////////////////////////////////////////

	reg.POST("/register/:database/:tool", func(c *gin.Context) {
		dbName := platform.NormalizeDB(c.Param("database"))
		tool := strings.ToLower(c.Param("tool"))

		if !validRegistrationTarget(dbName, tool) {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "unknown database or observability tool",
			})
			return
		}

		scriptPath :=
			"observability/" +
				tool +
				"/registration/docker/" +
				dbName +
				"/register.sh"

		lifecycle.Execute(
			c,
			lifecycle.LifecycleRequest{
				Platform:    tool,
				Action:      "register",
				Environment: "local",
				Target:      "docker",
			},
			guardedRegisterCommand(dbName, tool, "bash "+scriptPath, dockerDatabaseAbsent), // dbplat-register-requires-db
		)
	})

	///////////////////////////////////////////////////////////////////////////
	// Kubernetes register
	///////////////////////////////////////////////////////////////////////////

	reg.POST("/register/:database/:tool/kubernetes", func(c *gin.Context) {
		dbName := platform.NormalizeDB(c.Param("database"))
		tool := strings.ToLower(c.Param("tool"))

		if !validRegistrationTarget(dbName, tool) {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "unknown database or observability tool",
			})
			return
		}

		kubernetesRegistrationScripts := map[string]string{
			"splunk:mysql":    "observability/splunk/registration/kubernetes/mysql/register.sh",
			"splunk:mongodb":  "observability/splunk/registration/kubernetes/mongodb/register.sh",
			"splunk:postgres": "observability/splunk/registration/kubernetes/postgres/register.sh",
			"splunk:sybase":   "observability/splunk/registration/kubernetes/sybase/register.sh",

			"pmm:mysql":    "observability/pmm/registration/kubernetes/mysql/register_pxc_service.sh",
			"pmm:mongodb":  "observability/pmm/registration/kubernetes/mongodb/register_mongodb_replicaset.sh",
			"pmm:postgres": "observability/pmm/registration/kubernetes/postgres/register_cnpg_service.sh",

			"newrelic:mongodb":  "observability/newrelic/registration/kubernetes/mongodb/register.sh",
			"newrelic:mysql":    "observability/newrelic/registration/kubernetes/mysql/register.sh",
			"newrelic:postgres": "observability/newrelic/registration/kubernetes/postgres/register.sh",
			"newrelic:sybase":   "observability/newrelic/registration/kubernetes/sybase/register.sh",
		}

		key := tool + ":" + dbName

		scriptPath, known := kubernetesRegistrationScripts[key]
		if !known {
			c.JSON(http.StatusOK, gin.H{
				"success": false,
				"output": "[NOT IMPLEMENTED] No Kubernetes registration " +
					"script is wired for " + tool + "+" + dbName + ".",
			})
			return
		}

		lifecycle.Execute(
			c,
			lifecycle.LifecycleRequest{
				Platform:    tool,
				Action:      "register",
				Environment: "cloud",
				Target:      "kubernetes",
			},
			guardedRegisterCommand(dbName, tool, "bash "+scriptPath, databaseAbsent), // dbplat-register-requires-db
		)
	})

	///////////////////////////////////////////////////////////////////////////
	// Docker unregister
	///////////////////////////////////////////////////////////////////////////

	reg.POST("/unregister/:database/:tool", func(c *gin.Context) {
		dbName := platform.NormalizeDB(c.Param("database"))
		tool := strings.ToLower(c.Param("tool"))

		if !validRegistrationTarget(dbName, tool) {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "unknown database or observability tool",
			})
			return
		}

		scriptPath :=
			"observability/" +
				tool +
				"/registration/docker/" +
				dbName +
				"/unregister.sh"

		lifecycle.Execute(
			c,
			lifecycle.LifecycleRequest{
				Platform:    tool,
				Action:      "unregister",
				Environment: "local",
				Target:      "docker",
			},
			"bash "+scriptPath,
		)
	})

	///////////////////////////////////////////////////////////////////////////
	// Kubernetes unregister
	///////////////////////////////////////////////////////////////////////////

	reg.POST("/unregister/:database/:tool/kubernetes", func(c *gin.Context) {
		dbName := platform.NormalizeDB(c.Param("database"))
		tool := strings.ToLower(c.Param("tool"))

		if !validRegistrationTarget(dbName, tool) {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "unknown database or observability tool",
			})
			return
		}

		key := tool + ":" + dbName

		scriptPath, known := kubernetesUnregistrationScripts[key]
		if !known {
			c.JSON(http.StatusOK, gin.H{
				"success": false,
				"output": "[NOT IMPLEMENTED] No Kubernetes unregister " +
					"script is wired for " + tool + "+" + dbName + ".",
			})
			return
		}

		lifecycle.Execute(
			c,
			lifecycle.LifecycleRequest{
				Platform:    tool,
				Action:      "unregister",
				Environment: "cloud",
				Target:      "kubernetes",
			},
			"bash "+scriptPath,
		)
	})

	///////////////////////////////////////////////////////////////////////////
	// Docker validate
	///////////////////////////////////////////////////////////////////////////

	reg.POST("/validate/:database/:tool", func(c *gin.Context) {
		dbName := platform.NormalizeDB(c.Param("database"))
		tool := strings.ToLower(c.Param("tool"))

		if !validRegistrationTarget(dbName, tool) {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "unknown database or observability tool",
			})
			return
		}

		scriptPath :=
			"observability/" +
				tool +
				"/registration/docker/" +
				dbName +
				"/validate.sh"

		lifecycle.Execute(
			c,
			lifecycle.LifecycleRequest{
				Platform:    tool,
				Action:      "validate",
				Environment: "local",
				Target:      "docker",
			},
			"bash "+scriptPath,
		)
	})

	///////////////////////////////////////////////////////////////////////////
	// Kubernetes validate
	///////////////////////////////////////////////////////////////////////////

	reg.POST("/validate/:database/:tool/kubernetes", func(c *gin.Context) {
		dbName := platform.NormalizeDB(c.Param("database"))
		tool := strings.ToLower(c.Param("tool"))

		if !validRegistrationTarget(dbName, tool) {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "unknown database or observability tool",
			})
			return
		}

		kubernetesValidationScripts := map[string]string{
			"splunk:mysql":    "observability/splunk/registration/kubernetes/mysql/validate.sh",
			"splunk:mongodb":  "observability/splunk/registration/kubernetes/mongodb/validate.sh",
			"splunk:postgres": "observability/splunk/registration/kubernetes/postgres/validate.sh",
			"splunk:sybase":   "observability/splunk/registration/kubernetes/sybase/validate.sh",

			"pmm:mysql":    "observability/pmm/registration/kubernetes/mysql/validate.sh", // dbplat-pmm-inventory: was a path that does not exist
			"pmm:mongodb":  "observability/pmm/registration/kubernetes/mongodb/validate.sh",
			"pmm:postgres": "observability/pmm/registration/kubernetes/postgres/validate.sh",

			"newrelic:mongodb":  "observability/newrelic/registration/kubernetes/mongodb/validate.sh",
			"newrelic:mysql":    "observability/newrelic/registration/kubernetes/mysql/validate.sh",
			"newrelic:postgres": "observability/newrelic/registration/kubernetes/postgres/validate.sh",
			"newrelic:sybase":   "observability/newrelic/registration/kubernetes/sybase/validate.sh",
		}

		key := tool + ":" + dbName

		scriptPath, known := kubernetesValidationScripts[key]
		if !known {
			c.JSON(http.StatusOK, gin.H{
				"success": false,
				"output": "[NOT IMPLEMENTED] No Kubernetes validation " +
					"script is wired for " + tool + "+" + dbName + ".",
			})
			return
		}

		lifecycle.Execute(
			c,
			lifecycle.LifecycleRequest{
				Platform:    tool,
				Action:      "validate",
				Environment: "cloud",
				Target:      "kubernetes",
			},
			"bash "+scriptPath,
		)
	})
}

// validRegistrationTarget performs the common API-boundary validation for
// every registration lifecycle operation.
func validRegistrationTarget(database, tool string) bool {
	return platform.ValidPlatforms[database] &&
		platform.ValidObservabilityTools[tool]
}

// dbplat-destroy-unregisters-first: package level so DESTROY can run the same UNREGISTER scripts.
var kubernetesUnregistrationScripts = map[string]string{
	"splunk:mysql":    "observability/splunk/registration/kubernetes/mysql/unregister.sh",
	"splunk:mongodb":  "observability/splunk/registration/kubernetes/mongodb/unregister.sh",
	"splunk:postgres": "observability/splunk/registration/kubernetes/postgres/unregister.sh",
	"splunk:sybase":   "observability/splunk/registration/kubernetes/sybase/unregister.sh",

	"pmm:mysql":    "observability/pmm/registration/kubernetes/mysql/unregister.sh",
	"pmm:mongodb":  "observability/pmm/registration/kubernetes/mongodb/unregister.sh",
	"pmm:postgres": "observability/pmm/registration/kubernetes/postgres/unregister.sh",

	"newrelic:mongodb":  "observability/newrelic/registration/kubernetes/mongodb/unregister.sh",
	"newrelic:mysql":    "observability/newrelic/registration/kubernetes/mysql/unregister.sh",
	"newrelic:postgres": "observability/newrelic/registration/kubernetes/postgres/unregister.sh",
	"newrelic:sybase":   "observability/newrelic/registration/kubernetes/sybase/unregister.sh",
}
