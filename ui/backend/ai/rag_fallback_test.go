package ai

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestSearchRunbooksFallsBackToLexicalWhenVectorIndexIsMissing(t *testing.T) {
	bundle := t.TempDir()
	docs := filepath.Join(bundle, "docs")
	if err := os.MkdirAll(docs, 0o755); err != nil {
		t.Fatal(err)
	}
	content := "# Database recovery\n\nUse the verified backup and recovery runbook to restore the database after validating the backup chain.\n"
	if err := os.WriteFile(filepath.Join(docs, "recovery.md"), []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}

	t.Setenv("RUNSHORE_KNOWLEDGE_DIR", bundle)
	t.Setenv("DBPLAT_DOCS_DIR", "")
	t.Setenv("RAG_RETRIEVAL_MODE", "hybrid")
	t.Setenv("RAG_INDEX_PATH", filepath.Join(bundle, "missing", "knowledge-index.json"))
	t.Setenv("RAG_QUERY_EMBED_URL", "")
	t.Setenv("RAG_EMBED_URL", "")

	d := &dispatcher{now: time.Now, timeout: time.Second, rag: newRAGRuntime()}
	res := d.searchRunbooks(&toolResult{}, "database backup recovery")
	if !res.Available {
		t.Fatalf("search_runbooks unavailable: reason=%s", res.Reason)
	}
	data, ok := res.Data.(map[string]any)
	if !ok {
		t.Fatalf("unexpected result data: %#v", res.Data)
	}
	if got := data["retrieval_status"]; got != "lexical_fallback" {
		t.Fatalf("retrieval_status = %v, want lexical_fallback", got)
	}
	if reason, ok := data["retrieval_fallback_reason"].(string); !ok || reason == "" {
		t.Fatalf("fallback reason missing: %#v", data["retrieval_fallback_reason"])
	}
	results, ok := data["results"].([]knowledgeResult)
	if !ok || len(results) == 0 {
		t.Fatalf("lexical fallback returned no results: %#v", data["results"])
	}
}

func TestSearchRunbooksUsesVectorAndHybridRetrievalWhenConfigured(t *testing.T) {
	bundle := t.TempDir()
	docs := filepath.Join(bundle, "docs")
	if err := os.MkdirAll(docs, 0o755); err != nil {
		t.Fatal(err)
	}
	content := "# Database recovery\n\nUse a verified database backup and recovery procedure before restoring service.\n"
	if err := os.WriteFile(filepath.Join(docs, "recovery.md"), []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}

	model := teiDefaultModel + "@test-revision"
	indexPath := filepath.Join(t.TempDir(), "knowledge-index.json")
	idx := &ragIndex{
		Format: ragIndexFormat, Version: ragIndexVersion, Model: model, Dims: 2,
		ChunkMin: chunkMinChars, ChunkMax: chunkMaxChars,
		Chunks: []ragIndexEntry{{
			ID: "docs/recovery.md#database-recovery#0", Source: "docs/recovery.md",
			Heading: "Database recovery", LineStart: 2, LineEnd: 3,
			Hash: strings.Repeat("a", 64), Text: "Use a verified database backup and recovery procedure before restoring service.",
			Vector: []float32{1, 0},
		}},
	}
	if _, _, err := writeRAGIndex(indexPath, idx); err != nil {
		t.Fatal(err)
	}

	t.Setenv("RUNSHORE_KNOWLEDGE_DIR", bundle)
	t.Setenv("DBPLAT_DOCS_DIR", "")
	t.Setenv("RAG_INDEX_PATH", indexPath)
	t.Setenv("RAG_QUERY_EMBED_URL", "")
	t.Setenv("RAG_EMBED_URL", "")

	for _, mode := range []string{"vector", "hybrid"} {
		t.Run(mode, func(t *testing.T) {
			t.Setenv("RAG_RETRIEVAL_MODE", mode)
			runtime := newRAGRuntime()
			runtime.embedder = &ragTestEmbedder{model: model, dims: 2, vectors: [][]float32{{1, 0}}}
			d := &dispatcher{now: time.Now, timeout: time.Second, rag: runtime}
			res := d.searchRunbooks(&toolResult{}, "database backup recovery")
			if !res.Available {
				t.Fatalf("search_runbooks unavailable: %s", res.Reason)
			}
			data, ok := res.Data.(map[string]any)
			if !ok {
				t.Fatalf("unexpected result data: %#v", res.Data)
			}
			if got := data["retrieval_status"]; got != mode {
				t.Fatalf("retrieval_status = %v, want %s", got, mode)
			}
			results, ok := data["results"].([]ragSearchResult)
			if !ok || len(results) == 0 || results[0].File != "docs/recovery.md" {
				t.Fatalf("%s results did not return the indexed source: %#v", mode, data["results"])
			}
		})
	}
}
