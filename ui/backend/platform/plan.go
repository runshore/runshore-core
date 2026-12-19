package platform

import (
	"net/http"
	"os"
	"strings"

	"github.com/gin-gonic/gin"
)

// validDeployActions / validDestroyActions back PlanHandler's deploy/
// destroy case checks below.
var validDeployActions = map[string]bool{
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

var validDestroyActions = map[string]bool{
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

// PlanHandler is a read-only preview of what a deploy/destroy/validate/
// assessment call will actually do.
//
// Deploy and destroy cloud actions use the provider-specific orchestration
// plan builders.
//
// Per-database cloud VALIDATE and ASSESSMENT actions are authorised here,
// but deliberately execute through the existing Kubernetes per-database
// routes. The active cloud provider determines which Kubernetes cluster is
// being used; execution/provider-context propagation is handled separately
// from this planning layer.
func PlanHandler(c *gin.Context) {
	var req struct {
		Provider string `json:"provider"`
		Action   string `json:"action"`
		Platform string `json:"platform"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": err.Error(),
		})
		return
	}

	provider := strings.ToLower(strings.TrimSpace(req.Provider))
	action := strings.ToLower(strings.TrimSpace(req.Action))
	platform := strings.ToLower(strings.TrimSpace(req.Platform))

	var plan executionPlan

	switch provider {
	case "docker", "kubernetes":
		plan = executionPlan{
			Action:   action,
			Platform: platform,
			Provider: provider,
			Steps: []planStep{
				{
					Step:        capitalizeFirst(action) + " " + platform,
					Conditional: false,
				},
			},
			RequiresApproval: true,
		}

	case "aws", "azure", "gcp":
		cp, known := cloudProviders[provider]

		if !known || !cp.Implemented {
			plan = executionPlan{
				Action:   action,
				Platform: platform,
				Provider: provider,
				Blocked:  true,
				BlockedReason: "Cloud provider '" + provider +
					"' is not implemented.",
			}
			break
		}

		switch action {
		case "deploy":
			if !validDeployActions[platform] {
				plan = executionPlan{
					Blocked: true,
					BlockedReason: "unknown platform for " +
						cp.Name +
						" deploy: " +
						platform,
				}
				break
			}

			plan = buildCloudDeployPlan(cp, platform)

		case "destroy":
			if !validDestroyActions[platform] {
				plan = executionPlan{
					Blocked: true,
					BlockedReason: "unknown platform for " +
						cp.Name +
						" destroy, or the underlying script has no case for it.",
				}
				break
			}

			plan = buildCloudDestroyPlan(cp, platform)

		case "validate":
			if !ValidPlatforms[platform] {
				plan = executionPlan{
					Action:   action,
					Platform: platform,
					Provider: cp.Name,
					Blocked:  true,
					BlockedReason: "Unsupported database platform for validation: " +
						platform,
				}
				break
			}

			plan = executionPlan{
				Action:   "validate",
				Platform: platform,
				Provider: cp.Name,
				Steps: []planStep{
					{
						Step:        "Validate " + platform,
						Conditional: false,
					},
				},
				RequiresApproval: true,
			}

		case "assessment":
			if !ValidPlatforms[platform] {
				plan = executionPlan{
					Action:   action,
					Platform: platform,
					Provider: cp.Name,
					Blocked:  true,
					BlockedReason: "Unsupported database platform for assessment: " +
						platform,
				}
				break
			}

			plan = executionPlan{
				Action:   "assessment",
				Platform: platform,
				Provider: cp.Name,
				Steps: []planStep{
					{
						Step:        "Assess " + platform,
						Conditional: false,
					},
				},
				RequiresApproval: true,
			}

		default:
			plan = executionPlan{
				Action:   action,
				Platform: platform,
				Provider: cp.Name,
				Blocked:  true,
				BlockedReason: "unsupported action for " +
					cp.Name +
					": " +
					action,
			}
		}

	case "eks", "multicloud", "cloud":
		// Legacy aliases retained for backward compatibility.
		repoRoot, rootErr := os.Getwd()

		if rootErr != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"error": rootErr.Error(),
			})
			return
		}

		repoRoot = strings.TrimSuffix(
			repoRoot,
			"/ui/backend",
		)

		repoRoot = strings.TrimSuffix(
			repoRoot,
			"ui/backend",
		)

		resolvedProviderKey :=
			resolveCloudProvider(repoRoot)

		cp, known :=
			cloudProviders[resolvedProviderKey]

		if !known || !cp.Implemented {
			plan = executionPlan{
				Action:   action,
				Platform: platform,
				Provider: resolvedProviderKey,
				Blocked:  true,
				BlockedReason: "Cloud provider '" +
					resolvedProviderKey +
					"' has no deploy/destroy scripts wired.",
			}
			break
		}

		switch action {
		case "deploy":
			if !validDeployActions[platform] {
				plan = executionPlan{
					Blocked: true,
					BlockedReason: "unknown platform for " +
						cp.Name +
						" deploy: " +
						platform,
				}
				break
			}

			plan = buildCloudDeployPlan(
				cp,
				platform,
			)

		case "destroy":
			if !validDestroyActions[platform] {
				plan = executionPlan{
					Blocked: true,
					BlockedReason: "unknown platform for " +
						cp.Name +
						" destroy: " +
						platform,
				}
				break
			}

			plan = buildCloudDestroyPlan(
				cp,
				platform,
			)

		case "validate":
			if !ValidPlatforms[platform] {
				plan = executionPlan{
					Action:   action,
					Platform: platform,
					Provider: cp.Name,
					Blocked:  true,
					BlockedReason: "Unsupported database platform for validation: " +
						platform,
				}
				break
			}

			plan = executionPlan{
				Action:   "validate",
				Platform: platform,
				Provider: cp.Name,
				Steps: []planStep{
					{
						Step:        "Validate " + platform,
						Conditional: false,
					},
				},
				RequiresApproval: true,
			}

		case "assessment":
			if !ValidPlatforms[platform] {
				plan = executionPlan{
					Action:   action,
					Platform: platform,
					Provider: cp.Name,
					Blocked:  true,
					BlockedReason: "Unsupported database platform for assessment: " +
						platform,
				}
				break
			}

			plan = executionPlan{
				Action:   "assessment",
				Platform: platform,
				Provider: cp.Name,
				Steps: []planStep{
					{
						Step:        "Assess " + platform,
						Conditional: false,
					},
				},
				RequiresApproval: true,
			}

		default:
			plan = executionPlan{
				Action:   action,
				Platform: platform,
				Provider: cp.Name,
				Blocked:  true,
				BlockedReason: "unsupported action for " +
					cp.Name +
					": " +
					action,
			}
		}

	default:
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "unknown provider: " + provider,
		})
		return
	}

	c.JSON(http.StatusOK, plan)
}
