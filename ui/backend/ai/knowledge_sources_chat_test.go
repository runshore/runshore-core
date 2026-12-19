package ai

import (
	"path/filepath"
	"testing"
)

func TestChatResponseCarriesKnowledgeSources(t *testing.T) {
	base := t.TempDir()
	docs := filepath.Join(base, "docs")
	writeDoc(t, docs, "troubleshooting.md", "# Disk\nThe node disk is full, so free disk space before restarting the database.\n")
	t.Setenv("DBPLAT_DOCS_DIR", docs)
	t.Setenv("DBPLAT_PATCH_SCRIPTS_DIR", "")
	t.Setenv("RUNSHORE_KNOWLEDGE_DIR", "")
	t.Setenv("RAG_RETRIEVAL_MODE", "lexical")
	fa := newFakeAnthropic(t,
		toolUseResponse(toolUse("tu_1", "search_runbooks", `{"query":"node disk full free disk space"}`)),
		textResponse("Free disk space first (docs/troubleshooting.md). The guide docs/invented-guide.md also agrees."))
	resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), &fakeProvider{}, 3), `{"message":"The node disk is full, what now?"}`))
	if len(resp.KnowledgeSources) == 0 {
		t.Fatalf("response has no knowledge_sources: %+v", resp)
	}
	first := resp.KnowledgeSources[0]
	if first.File != "docs/troubleshooting.md" || !first.Cited || first.LineStart < 1 || first.LineEnd < first.LineStart {
		t.Fatalf("first source = %+v", first)
	}
	if len(resp.UnverifiedSources) != 1 || resp.UnverifiedSources[0] != "docs/invented-guide.md" {
		t.Fatalf("unverified = %v", resp.UnverifiedSources)
	}
}

func TestChatResponseWithoutKnowledgeSearchHasNoKnowledgeSources(t *testing.T) {
	fa := newFakeAnthropic(t, textResponse("Hello."))
	resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), &fakeProvider{}, 3), `{"message":"hi"}`))
	if resp.KnowledgeSources != nil || resp.UnverifiedSources != nil {
		t.Fatalf("expected none, got %+v %v", resp.KnowledgeSources, resp.UnverifiedSources)
	}
}
