package ai

import (
	"strings"
	"testing"
	"time"
)

// dbplat-report-evidence: the workload sampler, the report data and the AI assessment sit four
// levels below runtime/evidence, the diagnostics two; Ask AI must list and read them. Deeper
// paths are still refused.
func TestReportAndDiagnosticsEvidenceVisible(t *testing.T) {
	root := evidenceTestRoot(t)
	base := time.Date(2026, 11, 3, 12, 0, 0, 0, time.UTC)
	want := []string{
		"workload/kubernetes/mysql/20261103_120000/samples.jsonl",
		"reports/kubernetes/mysql/20261103_120000/report.json",
		"reports/kubernetes/mysql/20261103_120000/ai.json",
		"diagnostics/kubernetes/diagnostics-mongodb-20261103_134000.txt",
	}
	for i, name := range want {
		writeEvidenceTestFile(t, root, name, "{}\n", base.Add(time.Duration(i)*time.Minute))
	}
	writeEvidenceTestFile(t, root, "a/b/c/d/e/too-deep.txt", "x", base.Add(10*time.Minute))
	files, _, err := listEvidenceFiles(root, "")
	if err != nil {
		t.Fatal(err)
	}
	seen := map[string]bool{}
	for _, f := range files {
		seen[f.Path] = true
	}
	for _, name := range want {
		if !seen[name] {
			t.Errorf("%s should be listed", name)
		}
		if _, _, err := safeEvidencePath(root, name); err != nil {
			t.Errorf("%s should be readable: %v", name, err)
		}
	}
	if seen["a/b/c/d/e/too-deep.txt"] {
		t.Error("a path five levels deep should not be listed")
	}
	if _, _, err := safeEvidencePath(root, "a/b/c/d/e/too-deep.txt"); err == nil {
		t.Error("a path five levels deep should be refused")
	}
}

// dbplat-freshness: the current-state and report rules reach the prompt on every scope.
func TestFreshnessRulesInPrompt(t *testing.T) {
	for _, scope := range []string{"", "kubernetes", "aws", "azure", "gcp"} {
		p := systemPrompt(scope)
		for _, want := range []string{"dbplat-freshness", "diagnostics-<database>", "PREVIOUS CONTAINER LOGS",
			"older than 15 minutes", "recommend pressing DIAGNOSTICS", "report.json", "available=false"} {
			if !strings.Contains(p, want) {
				t.Errorf("scope %q: system prompt missing %q", scope, want)
			}
		}
	}
}
