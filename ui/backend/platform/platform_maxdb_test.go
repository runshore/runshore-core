package platform

import (
	"testing"

	"database-assessment-platform/catalog"
)

// SAP MaxDB is a Kubernetes-only platform (decision 31 Dec 2026).
// These tests pin both halves of that decision.

func TestMaxDBIsAcceptedAsADatabasePlatform(t *testing.T) {
	if !ValidPlatforms["maxdb"] || !catalog.ValidPlatforms["maxdb"] {
		t.Fatal("platform.ValidPlatforms and catalog.ValidPlatforms must both accept maxdb")
	}
	if !ValidRegisterActions["maxdb"] {
		t.Fatal("platform.ValidRegisterActions must accept maxdb")
	}
}

// Specific exemption: the cloud orchestrator (AWS, Azure, GCP) has no MaxDB step.
func TestMaxDBIsExemptFromCloudOrchestratorActions(t *testing.T) {
	lists := map[string]map[string]bool{
		"platform.ValidDeployActions":  ValidDeployActions,
		"platform.ValidDestroyActions": ValidDestroyActions,
		"platform.validDeployActions":  validDeployActions,
		"platform.validDestroyActions": validDestroyActions,
		"catalog.ValidDeployActions":   catalog.ValidDeployActions,
		"catalog.ValidDestroyActions":  catalog.ValidDestroyActions,
	}
	for name, list := range lists {
		if list["maxdb"] {
			t.Errorf("%s lists maxdb, but the cloud orchestrator has no MaxDB step", name)
		}
	}
}
