package ai

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

type ragTestEmbedder struct {
	model   string
	dims    int
	vectors [][]float32
	err     error
}

func (e *ragTestEmbedder) Model() string { return e.model }
func (e *ragTestEmbedder) Dims() int     { return e.dims }
func (e *ragTestEmbedder) Embed(texts []string) ([][]float32, error) {
	if e.err != nil {
		return nil, e.err
	}
	if len(texts) != len(e.vectors) {
		return nil, errors.New("unexpected test embedding request size")
	}
	return e.vectors, nil
}

func TestRAGRuntimeLoadsIndexAndRetrievesVectorHits(t *testing.T) {
	path := filepath.Join(t.TempDir(), "knowledge-index.json")
	model := teiDefaultModel + "@test-revision"
	idx := &ragIndex{
		Format: ragIndexFormat, Version: ragIndexVersion, Model: model, Dims: 2,
		ChunkMin: 200, ChunkMax: 1500,
		Chunks: []ragIndexEntry{
			{ID: "docs/a.md#intro#0", Source: "docs/a.md", Heading: "Introduction", LineStart: 2, LineEnd: 6, Hash: strings.Repeat("a", 64), Text: "A relevant database recovery paragraph.", Vector: []float32{1, 0}},
			{ID: "docs/b.md#other#0", Source: "docs/b.md", Heading: "Other", LineStart: 4, LineEnd: 8, Hash: strings.Repeat("b", 64), Text: "An unrelated platform paragraph.", Vector: []float32{0, 1}},
		},
	}
	if changed, _, err := writeRAGIndex(path, idx); err != nil || !changed {
		t.Fatalf("write index: changed=%v err=%v", changed, err)
	}
	t.Setenv("RAG_INDEX_PATH", path)
	t.Setenv("RAG_QUERY_EMBED_URL", "")
	t.Setenv("RAG_EMBED_URL", "")

	runtime := newRAGRuntime()
	runtime.embedder = &ragTestEmbedder{model: model, dims: 2, vectors: [][]float32{{1, 0}}}
	results, err := runtime.vectorSearch("database recovery", 5)
	if err != nil {
		t.Fatalf("vectorSearch: %v", err)
	}
	if len(results) != 2 {
		t.Fatalf("got %d results, want 2", len(results))
	}
	if results[0].File != "docs/a.md" || results[0].VectorRank != 1 {
		t.Fatalf("top result = %+v, want docs/a.md at rank 1", results[0])
	}
	if results[0].VectorScore < 0.999 {
		t.Fatalf("top result similarity = %f, want approximately 1", results[0].VectorScore)
	}
}

func TestRAGRuntimeRejectsIndexModelMismatch(t *testing.T) {
	path := filepath.Join(t.TempDir(), "knowledge-index.json")
	idx := &ragIndex{
		Format: ragIndexFormat, Version: ragIndexVersion, Model: teiDefaultModel + "@expected", Dims: 2,
		Chunks: []ragIndexEntry{{ID: "a", Source: "docs/a.md", Hash: strings.Repeat("a", 64), Text: "a", Vector: []float32{1, 0}}},
	}
	if _, _, err := writeRAGIndex(path, idx); err != nil {
		t.Fatal(err)
	}
	t.Setenv("RAG_INDEX_PATH", path)
	runtime := newRAGRuntime()
	runtime.newEmbedder = func(string, int, time.Duration) (ragEmbedder, error) {
		return &ragTestEmbedder{model: teiDefaultModel + "@wrong", dims: 2, vectors: [][]float32{{1, 0}}}, nil
	}
	if _, err := runtime.vectorSearch("query", 1); err == nil || !strings.Contains(err.Error(), "does not match index") {
		t.Fatalf("expected model mismatch, got %v", err)
	}
}

func TestRAGRuntimeRejectsOversizedIndex(t *testing.T) {
	path := filepath.Join(t.TempDir(), "knowledge-index.json")
	if err := os.WriteFile(path, make([]byte, ragMaxIndexBytes+1), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("RAG_INDEX_PATH", path)
	if _, err := newRAGRuntime().loadIndex(); err == nil || !strings.Contains(err.Error(), "outside the allowed range") {
		t.Fatalf("expected size rejection, got %v", err)
	}
}
