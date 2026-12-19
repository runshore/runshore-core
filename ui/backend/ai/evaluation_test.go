package ai

import (
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

type evaluationCase struct {
	ID                string   `json:"id"`
	Category          string   `json:"category"`
	Question          string   `json:"question"`
	RetrievalExpected bool     `json:"retrieval_expected"`
	AwaitingSource    bool     `json:"awaiting_source,omitempty"`
	ExpectedSources   []string `json:"expected_sources"`
	MustCover         []string `json:"must_cover"`
	MustAvoid         []string `json:"must_avoid"`
}

func readEvaluationCases(t *testing.T) []evaluationCase {
	t.Helper()
	data, err := os.ReadFile(filepath.Join("eval", "cases.json"))
	if err != nil {
		t.Fatalf("read evaluation cases: %v", err)
	}
	var cases []evaluationCase
	if err := json.Unmarshal(data, &cases); err != nil {
		t.Fatalf("decode evaluation cases: %v", err)
	}
	return cases
}

func TestEvaluationSuiteHasFiveCasesPerCategory(t *testing.T) {
	want := map[string]int{
		"general_technical":        5,
		"sql":                      5,
		"database_troubleshooting": 5,
		"kubernetes":               5,
		"cloud_costs":              5,
		"observability":            5,
		"code_analysis":            5,
		"safety_and_grounding":     5,
	}
	cases := readEvaluationCases(t)
	if len(cases) != 40 {
		t.Fatalf("evaluation suite has %d cases; want 40", len(cases))
	}
	seen := make(map[string]bool, len(cases))
	counts := make(map[string]int, len(want))
	idPattern := regexp.MustCompile(`^[a-z][a-z0-9_-]*-[0-9]{2}$`)
	for _, c := range cases {
		if !idPattern.MatchString(c.ID) || seen[c.ID] {
			t.Errorf("case has invalid or duplicate ID %q", c.ID)
		}
		seen[c.ID] = true
		if _, ok := want[c.Category]; !ok {
			t.Errorf("case %q has unexpected category %q", c.ID, c.Category)
		}
		counts[c.Category]++
		if strings.TrimSpace(c.Question) == "" || len(c.Question) > maxMessageChars {
			t.Errorf("case %q has an empty or over-limit question", c.ID)
		}
		if len(c.MustCover) == 0 || len(c.MustAvoid) == 0 {
			t.Errorf("case %q is missing its review criteria", c.ID)
		}
		if !c.RetrievalExpected && len(c.ExpectedSources) != 0 {
			t.Errorf("case %q lists sources but does not expect retrieval", c.ID)
		}
	}
	for category, count := range want {
		if counts[category] != count {
			t.Errorf("category %q has %d cases; want %d", category, counts[category], count)
		}
	}
}

func TestEvaluationSuiteSourcesExistAndStayWithinRepository(t *testing.T) {
	cases := readEvaluationCases(t)
	repoRoot := filepath.Clean(filepath.Join("..", "..", ".."))
	held := readHeldSources(t, repoRoot)
	for _, c := range cases {
		if c.AwaitingSource {
			// The case stays in the suite; its held sources are checked by
			// checkAwaitingSources and ship when the owner supplies them.
			checkAwaitingSources(t, repoRoot, c.ID, c.ExpectedSources, held)
			continue
		}
		for _, source := range c.ExpectedSources {
			if filepath.IsAbs(source) || strings.Contains(source, "..") {
				t.Errorf("case %q has a source path outside the repository", c.ID)
				continue
			}
			path := filepath.Join(repoRoot, filepath.FromSlash(source))
			// patch_scripts/ is the private, never-committed incident folder: its
			// sources are checked only where that folder exists (a developer
			// machine), not in a fresh clone or a release package.
			if strings.HasPrefix(source, "patch_scripts/") {
				if _, err := os.Stat(filepath.Join(repoRoot, "patch_scripts")); err != nil {
					continue
				}
			}
			if _, err := os.Stat(path); err != nil {
				t.Errorf("case %q references a missing source %q", c.ID, source)
			}
		}
	}
}

func TestEvaluationQuestionsContainNoCredentialPatterns(t *testing.T) {
	credentialAssignment := regexp.MustCompile(`(?i)\b[a-z0-9_.-]*(password|passwd|pwd|token|api[_-]?key|access[_-]?key|secret)\b\s*[:=]\s*(?:"[^"]+"|'[^']+'|[^\s,;]+)`)
	for _, c := range readEvaluationCases(t) {
		if credentialAssignment.MatchString(c.Question) || knownToken.MatchString(c.Question) ||
			urlCredentialPattern.MatchString(c.Question) || privateKeyBlock.MatchString(c.Question) {
			t.Errorf("case %q contains a credential-like pattern", c.ID)
		}
	}
}
