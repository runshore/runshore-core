package discovery

import (
	"net/http"
	"os"
	"path/filepath"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
	"gopkg.in/yaml.v3"
)

// Metadata describes a discoverable platform or observability component.
type Metadata struct {
	ID               string   `yaml:"id" json:"id"`
	Type             string   `yaml:"type" json:"type"`
	Name             string   `yaml:"name" json:"name"`
	SupportedTargets []string `yaml:"supported_targets,omitempty" json:"supported_targets,omitempty"`
}

// LoadMetadata discovers all metadata.yaml files beneath the supplied
// directory and returns their parsed contents.
func LoadMetadata(root string) ([]Metadata, error) {

	result := make([]Metadata, 0)

	entries, err := os.ReadDir(root)
	if err != nil {
		return result, err
	}

	for _, entry := range entries {

		if !entry.IsDir() {
			continue
		}

		metadataFile := filepath.Join(
			root,
			entry.Name(),
			"metadata.yaml",
		)

		data, err := os.ReadFile(metadataFile)
		if err != nil {
			continue
		}

		var metadata Metadata

		if err := yaml.Unmarshal(data, &metadata); err != nil {
			continue
		}

		result = append(result, metadata)
	}

	return result, nil
}

// RegisterRoutes registers the discovery API.
func RegisterRoutes(router *gin.Engine) {

	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		// return the error appropriately for the function
	}

	router.GET("/api/v1/platforms", func(c *gin.Context) {

		platforms, err := LoadMetadata(
			filepath.Join(
				repoRoot,
				"db-platform",
			),
		)

		if err != nil {
			c.JSON(
				http.StatusInternalServerError,
				gin.H{
					"error": err.Error(),
				},
			)
			return
		}

		c.JSON(http.StatusOK, platforms)
	})

	router.GET("/api/v1/observability", func(c *gin.Context) {

		tools, err := LoadMetadata(
			filepath.Join(
				repoRoot,
				"observability",
			),
		)

		if err != nil {
			c.JSON(
				http.StatusInternalServerError,
				gin.H{
					"error": err.Error(),
				},
			)
			return
		}

		c.JSON(http.StatusOK, tools)
	})
}
