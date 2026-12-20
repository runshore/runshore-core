package ai

import "testing"

func TestLimitKnowledgeResultsKeepsSourceDiversity(t *testing.T) {
	results := []knowledgeResult{
		{SourceType: "doc", File: "docs/a.md", Score: 150},
		{SourceType: "doc", File: "docs/b.md", Score: 140},
		{SourceType: "doc", File: "docs/c.md", Score: 130},
		{SourceType: "doc", File: "docs/d.md", Score: 120},
		{SourceType: "doc", File: "docs/e.md", Score: 110},
		{SourceType: "doc", File: "docs/f.md", Score: 100},
		{SourceType: "script", File: "patch_scripts/check.sh", Score: 45},
		{SourceType: "script", File: "support/free_docker_space.sh", Score: 35},
	}

	got := limitKnowledgeResults(results, 5)
	if len(got) != 5 {
		t.Fatalf("expected five results, got %d: %+v", len(got), got)
	}

	families := make(map[string]bool)
	for i, item := range got {
		families[knowledgeSourceFamily(item)] = true
		if i > 0 && got[i].Score > got[i-1].Score {
			t.Fatalf("results are not in descending relevance order: %+v", got)
		}
	}
	for _, required := range []string{"docs", "patch_scripts", "support"} {
		if !families[required] {
			t.Errorf("expected a result from %q, got %+v", required, got)
		}
	}
}
