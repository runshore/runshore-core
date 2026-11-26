package ai

import "testing"

// dbplat-live-logs: the live log folders are approved; anything wider or different is not.
func TestLiveLogFoldersApproved(t *testing.T) {
	for _, p := range []string{"logs", "runtime/executions", "shared/logs/postgres", "shared/logs/platform",
		"shared/logs/gcp", "platform/cloud/aws/eks/runtime/logs", "platform/cloud/gcp/gke/runtime/logs", "docs/reference"} {
		if _, err := validEvidenceSourcePath(p); err != nil {
			t.Errorf("%s should be approved: %v", p, err)
		}
	}
	for _, p := range []string{"shared/logs", "shared/logs/x", "shared/logs/postgres/pitr", "logs/sub", "runtime/state",
		"platform/cloud/aws", "platform/cloud/aws/eks", "docs", "docs/demos", "ui/backend", "scripts/runtime", "runtime/executions/x"} {
		if _, err := validEvidenceSourcePath(p); err == nil {
			t.Errorf("%s should be refused", p)
		}
	}
}
