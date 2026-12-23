package platform

import (
	"testing"

	"database-assessment-platform/catalog"
)

// SQL Server is a Kubernetes-only platform for now (decision 23 Dec 2026).
// These tests pin both halves of that decision.

func TestSQLServerIsAcceptedAsADatabasePlatform(t *testing.T) {
	if !ValidPlatforms["sqlserver"] {
		t.Fatal("platform.ValidPlatforms must accept sqlserver")
	}
	if !ValidRegisterActions["sqlserver"] {
		t.Fatal("platform.ValidRegisterActions must accept sqlserver")
	}
}

func TestPlatformListsAgreeBetweenPlatformAndCatalog(t *testing.T) {
	for name := range ValidPlatforms {
		if !catalog.ValidPlatforms[name] {
			t.Errorf("%q is in platform.ValidPlatforms but not catalog.ValidPlatforms", name)
		}
	}
	for name := range catalog.ValidPlatforms {
		if !ValidPlatforms[name] {
			t.Errorf("%q is in catalog.ValidPlatforms but not platform.ValidPlatforms", name)
		}
	}
}

// Specific exemption: the cloud orchestrator (AWS, Azure, GCP bootstrap
// deploy.sh) has no SQL Server step yet. When one is added and tested on a
// real cloud cluster, change these expectations in the same commit.
func TestSQLServerIsExemptFromCloudOrchestratorActions(t *testing.T) {
	lists := map[string]map[string]bool{
		"ValidDeployActions":   ValidDeployActions,
		"ValidDestroyActions":  ValidDestroyActions,
		"validDeployActions":   validDeployActions,
		"validDestroyActions":  validDestroyActions,
		"catalogDeployActions": catalog.ValidDeployActions,
		"catalogDestroyAction": catalog.ValidDestroyActions,
	}
	for name, list := range lists {
		if list["sqlserver"] {
			t.Errorf("%s lists sqlserver, but the cloud orchestrator has no SQL Server step yet", name)
		}
	}
}
