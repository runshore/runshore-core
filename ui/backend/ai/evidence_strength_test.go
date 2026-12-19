package ai

import (
	"path/filepath"
	"strings"
	"testing"
)

func TestLexicalEvidenceRule(t *testing.T) {
	res := []knowledgeResult{{Heading: "Disk space", Text: "free the node disk before restarting the database"}}
	if s, n := lexicalEvidence("node disk full before restarting database", res); s != "adequate" || n != "" {
		t.Fatalf("got %s %q", s, n)
	}
	if s, n := lexicalEvidence("restore a redis snapshot onto a new node", res); s != "weak" || !strings.Contains(n, "Weak match") {
		t.Fatalf("got %s %q", s, n)
	}
	if s, _ := lexicalEvidence("disk", res); s != "adequate" {
		t.Fatalf("a one-term question that matches must not be weak, got %s", s)
	}
	if s, n := lexicalEvidence("anything useful here", nil); s != "weak" || n == "" {
		t.Fatalf("no results must be weak, got %s", s)
	}
}

// TestEvidenceStrengthSeparatesAnswerableFromOutOfCorpus holds the measured rule to
// its measured performance on the shipped bundle: it may flag at most 5% of
// answerable questions and must flag at least 65% of out-of-corpus questions.
func TestEvidenceStrengthSeparatesAnswerableFromOutOfCorpus(t *testing.T) {
	t.Setenv("DBPLAT_PATCH_SCRIPTS_DIR", "")
	t.Setenv("RUNSHORE_KNOWLEDGE_DIR", "")
	repoRoot := filepath.Clean(filepath.Join("..", "..", ".."))
	entries := readManifest(t, repoRoot)
	docRoot, missing := buildManifestBundle(t, repoRoot, entries)
	if len(missing) > 0 {
		t.Fatalf("manifest sources are missing: %v", missing)
	}
	inManifest := map[string]bool{}
	for _, e := range entries {
		inManifest[e] = true
	}
	var answerable, answerableWeak, outOfCorpus, outWeak int
	for _, c := range loadRetrievalCases(t) {
		if c.AwaitingSource {
			continue
		}
		q := boundedQuery(c.Question)
		res, _, _ := searchKnowledge(docRoot, q)
		strength, _ := lexicalEvidence(q, res)
		switch {
		case len(c.ExpectedSources) > 0 && evaluateRetrievalCase(docRoot, inManifest, c).Class == retrievalClassScored:
			answerable++
			if strength == "weak" {
				answerableWeak++
				t.Logf("answerable but flagged weak: %s", c.ID)
			}
		case len(c.ExpectedSources) == 0 && strings.HasPrefix(c.Trap, "Out of corpus"):
			outOfCorpus++
			if strength == "weak" {
				outWeak++
			}
		}
	}
	if answerable < 30 || outOfCorpus < 20 {
		t.Fatalf("measurement set too small: %d answerable, %d out-of-corpus", answerable, outOfCorpus)
	}
	t.Logf("flagged weak: %d of %d answerable, %d of %d out-of-corpus", answerableWeak, answerable, outWeak, outOfCorpus)
	if float64(answerableWeak) > 0.05*float64(answerable) {
		t.Errorf("too many answerable questions flagged weak: %d of %d", answerableWeak, answerable)
	}
	if float64(outWeak) < 0.65*float64(outOfCorpus) {
		t.Errorf("too few out-of-corpus questions flagged weak: %d of %d", outWeak, outOfCorpus)
	}
}
