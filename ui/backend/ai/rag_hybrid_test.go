package ai

import "testing"

func TestHybridSearchResultsFusesOnlyOverlappingSourceRanges(t *testing.T) {
	lexical := []knowledgeResult{
		{SourceType: "doc", File: "docs/recovery.md", Heading: "Restore", LineStart: 10, LineEnd: 30, Score: 80, Text: "lexical excerpt"},
		{SourceType: "doc", File: "docs/other.md", Heading: "Other", LineStart: 2, LineEnd: 8, Score: 40, Text: "lexical only"},
	}
	vector := []ragSearchResult{
		{SourceType: "knowledge_chunk", File: "docs/recovery.md", Heading: "Backup > Restore", LineStart: 14, LineEnd: 18, Text: "vector recovery chunk", VectorRank: 1, VectorScore: 0.91, IndexChunkID: "recovery-1"},
		{SourceType: "knowledge_chunk", File: "docs/new.md", Heading: "Failover", LineStart: 3, LineEnd: 7, Text: "vector-only chunk", VectorRank: 2, VectorScore: 0.82, IndexChunkID: "new-1"},
	}

	got := hybridSearchResults(lexical, vector, 5)
	if len(got) != 3 {
		t.Fatalf("got %d results, want 3", len(got))
	}
	if got[0].IndexChunkID != "recovery-1" || got[0].LexicalRank != 1 || got[0].VectorRank != 1 {
		t.Fatalf("first result was not fused by overlapping line range: %+v", got[0])
	}
	if got[1].IndexChunkID != "new-1" || got[1].VectorRank != 2 || got[1].LexicalRank != 0 {
		t.Fatalf("second result should be vector-only: %+v", got[1])
	}
	if got[2].File != "docs/other.md" || got[2].LexicalRank != 2 || got[2].VectorRank != 0 {
		t.Fatalf("third result should retain unmatched lexical evidence: %+v", got[2])
	}
}

func TestConfiguredRAGRetrievalMode(t *testing.T) {
	for _, mode := range []string{"lexical", "vector", "hybrid"} {
		t.Setenv("RAG_RETRIEVAL_MODE", mode)
		got, err := configuredRAGRetrievalMode()
		if err != nil || got != mode {
			t.Fatalf("mode %q: got %q, err %v", mode, got, err)
		}
	}
	t.Setenv("RAG_RETRIEVAL_MODE", "surprise")
	got, err := configuredRAGRetrievalMode()
	if got != "lexical" || err == nil {
		t.Fatalf("invalid mode: got %q, err %v", got, err)
	}
	t.Setenv("RAG_RETRIEVAL_MODE", "")
	got, err = configuredRAGRetrievalMode()
	if got != "hybrid" || err != nil {
		t.Fatalf("default mode: got %q, err %v", got, err)
	}
}
