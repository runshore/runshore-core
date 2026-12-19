package ai

import (
	"strings"
	"testing"
)

func TestPlatformFactsInPromptForEveryDatabase(t *testing.T) {
	p := systemPrompt("aws")
	for _, want := range []string{
		"MySQL = Percona XtraDB Cluster", "PostgreSQL = CloudNativePG",
		"MongoDB = Percona Server for MongoDB", "Sybase = SAP ASE",
		"PMM", "New Relic", "Splunk", "CloudWatch", "not runtime state",
	} {
		if !strings.Contains(p, want) {
			t.Errorf("system prompt missing platform fact %q", want)
		}
	}
	if !strings.Contains(p, "CURRENT TIME") {
		t.Error("current time lost from the prompt")
	}
}
