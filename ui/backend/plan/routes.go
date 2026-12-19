package plan

import (
	"net/http"
	"strings"

	"database-assessment-platform/platform"

	"github.com/gin-gonic/gin"
)

// Plan describes the execution plan returned to the frontend.
type Plan struct {
	Action string   `json:"action"`
	Target string   `json:"target"`
	Steps  []string `json:"steps"`
}

func validPlatform(c *gin.Context) (string, bool) {

	p := strings.ToLower(c.Param("platform"))

	if !platform.ValidPlatforms[p] {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "unknown platform",
		})
		return "", false
	}

	return p, true
}

// RegisterRoutes registers the planning API.
func RegisterRoutes(router *gin.Engine) {

	plan := router.Group("/api/v1/plan")

	plan.GET("/deploy/:platform", func(c *gin.Context) {

		p, ok := validPlatform(c)
		if !ok {
			return
		}

		c.JSON(http.StatusOK, Plan{
			Action: "deploy",
			Target: p,
			Steps: []string{
				"Discover platform metadata",
				"Deploy runtime",
				"Validate startup",
				"Register inventory",
				"Prepare assessment workspace",
			},
		})
	})

	plan.GET("/assessment/:platform", func(c *gin.Context) {

		p, ok := validPlatform(c)
		if !ok {
			return
		}

		c.JSON(http.StatusOK, Plan{
			Action: "assessment",
			Target: p,
			Steps: []string{
				"Deploy schema",
				"Seed baseline data",
				"Generate workload",
				"Create PITR marker",
				"Execute recovery validation",
				"Generate evidence",
			},
		})
	})

	plan.GET("/destroy/:platform", func(c *gin.Context) {

		p, ok := validPlatform(c)
		if !ok {
			return
		}

		c.JSON(http.StatusOK, Plan{
			Action: "destroy",
			Target: p,
			Steps: []string{
				"Stop runtime",
				"Remove containers",
				"Remove runtime artifacts",
				"Cleanup assessment state",
			},
		})
	})
}
