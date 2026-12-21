package ai

// retrieval_cases_test.go - RunShore RAG M1 (ADR-003): validity checks for
// eval/retrieval_cases.json. It checks the case file only; no search is run.

import (
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func TestRetrievalCasesFileIsValid(t *testing.T) {
	data, err := os.ReadFile(filepath.Join("eval", "retrieval_cases.json"))
	if err != nil {
		t.Fatalf("read eval/retrieval_cases.json: %v", err)
	}
	var extra []retrievalCase
	if err := json.Unmarshal(data, &extra); err != nil {
		t.Fatalf("parse eval/retrieval_cases.json: %v", err)
	}

	repoRoot := filepath.Clean(filepath.Join("..", "..", ".."))
	inManifest := map[string]bool{}
	for _, e := range readManifest(t, repoRoot) {
		inManifest[e] = true
	}
	held := readHeldSources(t, repoRoot)

	total := len(extra)
	for _, c := range readEvaluationCases(t) {
		if c.RetrievalExpected {
			total++
		}
	}
	if total < 40 {
		t.Errorf("retrieval cases total %d; want at least 40", total)
	}

	idPattern := regexp.MustCompile(`^retrieval-[0-9]{2}$`)
	credential := regexp.MustCompile(`(?i)\b[a-z0-9_.-]*(password|passwd|pwd|token|api[_-]?key|access[_-]?key|secret)\b\s*[:=]\s*\S+`)
	seen := map[string]bool{}
	engines := map[string]bool{}
	tools := map[string]bool{}
	traps := 0
	for _, c := range extra {
		if !idPattern.MatchString(c.ID) || seen[c.ID] {
			t.Errorf("case has invalid or duplicate ID %q", c.ID)
		}
		seen[c.ID] = true
		if strings.TrimSpace(c.Question) == "" || len(c.Question) > maxQueryChars {
			t.Errorf("case %q has an empty question or one over %d characters (the search_runbooks limit)", c.ID, maxQueryChars)
		}
		if credential.MatchString(c.Question) || knownToken.MatchString(c.Question) ||
			urlCredentialPattern.MatchString(c.Question) || privateKeyBlock.MatchString(c.Question) {
			t.Errorf("case %q contains a credential-like pattern", c.ID)
		}
		for _, s := range c.ExpectedSources {
			if filepath.IsAbs(s) || strings.Contains(s, "..") {
				t.Errorf("case %q has a source path outside the repository: %q", c.ID, s)
			} else if !inManifest[s] && !c.AwaitingSource {
				t.Errorf("case %q expects %q, which is not in knowledge/manifest.txt", c.ID, s)
			}
		}
		if c.AwaitingSource {
			checkAwaitingSources(t, repoRoot, c.ID, c.ExpectedSources, held)
		}
		if c.Engine != "" {
			engines[c.Engine] = true
		}
		if c.Tool != "" {
			tools[c.Tool] = true
		}
		if c.Trap != "" {
			traps++
		}
	}
	for _, e := range []string{"mysql", "postgresql", "mongodb", "sap_ase"} {
		if !engines[e] {
			t.Errorf("no retrieval case covers engine %q", e)
		}
	}
	for _, tool := range []string{"pmm", "new_relic", "splunk"} {
		if !tools[tool] {
			t.Errorf("no retrieval case covers observability tool %q", tool)
		}
	}
	if traps < 3 {
		t.Errorf("only %d trap cases; want the SAP ASE/PMM, PostgreSQL/PMM and PostgreSQL/New Relic traps", traps)
	}
}
