package ai

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// RunShore 2 r5 phase 3: an index may only ship if it describes exactly the
// corpus that ships. These tests build small indexes with the offline fake
// embedder and check every way an index can go stale.

func verifyFixture(t *testing.T) ([]knowledgeChunk, *ragIndex, *fakeEmbedder) {
	t.Helper()
	chunks := append(chunkFile("docs/a.md", "# A\n\nFirst file text about disks.\n"),
		chunkFile("docs/b.md", "# B\n\nSecond file text about networks.\n")...)
	emb := &fakeEmbedder{dims: 8}
	idx, _, err := buildRAGIndex(chunks, nil, emb)
	if err != nil {
		t.Fatal(err)
	}
	return chunks, idx, emb
}

func TestVerifyRAGIndexAcceptsACurrentIndex(t *testing.T) {
	chunks, idx, emb := verifyFixture(t)
	if p := verifyRAGIndex(idx, chunks, emb.Model(), emb.Dims()); len(p) != 0 {
		t.Fatalf("a current index was rejected: %v", p)
	}
}

func TestVerifyRAGIndexRejectsStaleIndexes(t *testing.T) {
	chunks, idx, emb := verifyFixture(t)
	cases := []struct {
		name   string
		chunks []knowledgeChunk
		model  string
		dims   int
		want   string
	}{
		{"file removed from the corpus", chunkFile("docs/a.md", "# A\n\nFirst file text about disks.\n"), emb.Model(), emb.Dims(), "not in the shipped corpus"},
		{"file added to the corpus", append(append([]knowledgeChunk{}, chunks...), chunkFile("docs/c.md", "# C\n\nNew.\n")...), emb.Model(), emb.Dims(), "is not in the index"},
		{"text edited", append(chunkFile("docs/a.md", "# A\n\nFirst file text, now edited.\n"), chunkFile("docs/b.md", "# B\n\nSecond file text about networks.\n")...), emb.Model(), emb.Dims(), "older text"},
		{"other model", chunks, "another-model", emb.Dims(), "release requires"},
		{"other dimensions", chunks, emb.Model(), 384, "dimensions"},
	}
	for _, c := range cases {
		p := verifyRAGIndex(idx, c.chunks, c.model, c.dims)
		if len(p) == 0 || !strings.Contains(strings.Join(p, "\n"), c.want) {
			t.Errorf("%s: expected a problem containing %q, got %v", c.name, c.want, p)
		}
	}
	if p := verifyRAGIndex(nil, chunks, emb.Model(), emb.Dims()); len(p) == 0 {
		t.Error("a missing index must be a problem")
	}
}

// TestRAGIndexVerifyFile is run by scripts/release/build_rag_index.sh. It is
// skipped unless RAG_VERIFY_INDEX names an index file. It checks that file
// against the corpus of this checkout (the staged release when run there).
func TestRAGIndexVerifyFile(t *testing.T) {
	path := strings.TrimSpace(os.Getenv("RAG_VERIFY_INDEX"))
	if path == "" {
		t.Skip("set RAG_VERIFY_INDEX=<file> to verify a built index (scripts/release/build_rag_index.sh)")
	}
	wantModel := teiDefaultModel
	if m := strings.TrimSpace(os.Getenv("RAG_VERIFY_MODEL")); m != "" {
		wantModel = m
	}
	wantDims := teiDefaultDims
	idx, err := loadRAGIndex(filepath.Clean(path))
	if err != nil || idx == nil {
		t.Fatalf("cannot load %s: %v", path, err)
	}
	if strings.HasPrefix(wantModel, "fake-") {
		wantDims = idx.Dims
	}
	chunks := bundleChunks(t)
	if len(chunks) == 0 {
		t.Fatal("no chunks from the knowledge bundle")
	}
	if p := verifyRAGIndex(idx, chunks, wantModel, wantDims); len(p) != 0 {
		for i, line := range p {
			if i == 15 {
				t.Logf("... and %d more", len(p)-15)
				break
			}
			t.Log(line)
		}
		t.Fatalf("index does not match the shipped corpus: %d problem(s)", len(p))
	}
	t.Logf("RAG_INDEX_VERIFIED model=%s dims=%d chunks=%d", idx.Model, idx.Dims, len(idx.Chunks))
}
