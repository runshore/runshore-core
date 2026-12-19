package scope

import (
	"os"
	"strings"
	"testing"
)

// TestCloudScopesSelectableWithoutCluster keeps AWS, Azure and GCP aligned:
// selecting a cloud scope with nothing deployed must never be refused. A
// provider that returns one of these "nothing configured / nothing found"
// errors again would block switching to that scope (seen live, Oct 2026).
func TestCloudScopesSelectableWithoutCluster(t *testing.T) {
	src, err := os.ReadFile("manager.go")
	if err != nil {
		t.Fatalf("read manager.go: %v", err)
	}
	refusals := []string{
		"aws scope selected, but no AWS region is configured",
		"AZURE_AKS_CLUSTER or AZURE_RESOURCE_GROUP is not configured",
		"no GCP project is configured\"",
		"no GKE cluster was found in",
	}
	for _, r := range refusals {
		if strings.Contains(string(src), r) {
			t.Errorf("cloud scope parity broken: manager.go refuses a scope with %q -- "+
				"nothing deployed is a valid state for every cloud provider", r)
		}
	}
	for _, provider := range []string{"aws", "azure", "gcp"} {
		if !strings.Contains(string(src), "[scope] "+provider+" selected:") {
			t.Errorf("cloud scope parity: no 'nothing deployed' handling found for %s", provider)
		}
	}
}
