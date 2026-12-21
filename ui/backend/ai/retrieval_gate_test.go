package ai

// retrieval_gate_test.go - RunShore 2 r5 phase 2. The lexical search over the
// reviewed knowledge bundle must keep finding the expected source in its top
// results. The floor is the measured result on the shipped bundle; a drop below
// it fails the release. Cases awaiting a held source are not scored.

import (
	"path/filepath"
	"testing"
)

func TestRetrievalLexicalFloorOnShippedBundle(t *testing.T) {
	t.Setenv("DBPLAT_PATCH_SCRIPTS_DIR", "")
	t.Setenv("RUNSHORE_KNOWLEDGE_DIR", "")
	repoRoot := filepath.Clean(filepath.Join("..", "..", ".."))
	entries := readManifest(t, repoRoot)
	docRoot, missing := buildManifestBundle(t, repoRoot, entries)
	if len(missing) > 0 {
		t.Fatalf("manifest sources are missing from the package: %v", missing)
	}
	inManifest := map[string]bool{}
	for _, e := range entries {
		inManifest[e] = true
	}
	scored, hits := 0, 0
	for _, c := range loadRetrievalCases(t) {
		if c.AwaitingSource {
			continue
		}
		o := evaluateRetrievalCase(docRoot, inManifest, c)
		if o.Class != retrievalClassScored {
			continue
		}
		scored++
		if o.Rank > 0 {
			hits++
		} else {
			t.Errorf("case %s: no expected source in the top results for %q (expected %v)", c.ID, o.Query, c.ExpectedSources)
		}
	}
	if scored < 1 {
		t.Fatalf("only %d scored cases; the suite must keep at least %d", scored, 1)
	}
	t.Logf("lexical hit rate on the shipped bundle: %d of %d scored cases", hits, scored)
}
