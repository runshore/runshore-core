package inventory

import (
	"net/http"
	"os/exec"
	"strings"

	"github.com/gin-gonic/gin"
)

// RegisterRoutes registers the inventory API endpoints.
func RegisterRoutes(router *gin.Engine) {

	router.GET("/api/v1/inventory", func(c *gin.Context) {

		// containerd edition: list the pods of the K3s cluster, one name per line.
		cmd := exec.Command(
			"kubectl",
			"get",
			"pods",
			"-A",
			"-o",
			"jsonpath={range .items[*]}{.metadata.name}{\"\\n\"}{end}",
		)

		output, err := cmd.Output()
		if err != nil {
			c.JSON(
				http.StatusInternalServerError,
				gin.H{
					"error": err.Error(),
				},
			)
			return
		}

		lines := strings.Split(string(output), "\n")
		containers := make([]string, 0, len(lines))

		for _, line := range lines {

			name := strings.TrimSpace(line)
			if name == "" {
				continue
			}

			containers = append(containers, name)
		}

		c.JSON(
			http.StatusOK,
			gin.H{
				"containers": containers,
			},
		)
	})
}
