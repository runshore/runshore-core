package ai

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

// index_test.go - RunShore RAG M2 step 2.3: tests for index.go, plus
// TestRAGIndexBuild, which tools/rag-index-build.sh runs to build the index
// file with the fake embedder. Nothing here touches Ask AI behaviour.

// fakeEmbedder is deterministic and offline: each vector is derived from
// SHA-256 of the text, so the same text always gives the same vector. The
// vectors carry no meaning (similar texts are NOT close); the fake exists to
// test the index format and incremental rebuilds before the real model
// (step 2.4). It lives only in tests, so it can never ship in the binary.
type fakeEmbedder struct {
	dims  int
	calls int // Embed calls
	texts int // texts embedded
}

func (f *fakeEmbedder) Model() string { return fmt.Sprintf("fake-sha256-%d", f.dims) }
func (f *fakeEmbedder) Dims() int     { return f.dims }

func (f *fakeEmbedder) Embed(texts []string) ([][]float32, error) {
	f.calls++
	f.texts += len(texts)
	out := make([][]float32, len(texts))
	for i, t := range texts {
		v := make([]float32, f.dims)
		for block := 0; block*8 < f.dims; block++ {
			h := sha256.Sum256([]byte(fmt.Sprintf("%d\x00%s", block, t)))
			for k := 0; k < 8 && block*8+k < f.dims; k++ {
				u := binary.LittleEndian.Uint32(h[4*k:])
				v[block*8+k] = float32(float64(u)/math.MaxUint32*2 - 1)
			}
		}
		n := vectorNorm(v)
		for j := range v {
			v[j] = float32(float64(v[j]) / n)
		}
		out[i] = v
	}
	return out, nil
}

// badEmbedder returns broken output to test the builder's checks.
type badEmbedder struct{ mode string }

func (b badEmbedder) Model() string { return "bad" }
func (b badEmbedder) Dims() int     { return 4 }
func (b badEmbedder) Embed(texts []string) ([][]float32, error) {
	switch b.mode {
	case "error":
		return nil, errors.New("service unavailable")
	case "count":
		return [][]float32{{1, 0, 0, 0}}, nil
	}
	out := make([][]float32, len(texts))
	for i := range out {
		if b.mode == "dims" {
			out[i] = []float32{1, 0}
		} else {
			out[i] = []float32{1, float32(math.NaN()), 0, 0}
		}
	}
	return out, nil
}

// sampleDoc is a small Markdown file with four sections that each become one
// chunk (each body is above chunkMinChars).
func sampleDoc(sections map[string]string, order []string) string {
	var b strings.Builder
	b.WriteString("# Guide\n\n")
	for _, name := range order {
		fmt.Fprintf(&b, "## %s\n\n%s\n\n", name, sections[name])
	}
	return b.String()
}

func sampleSections() (map[string]string, []string) {
	order := []string{"Install", "Configure", "Run", "Troubleshoot"}
	s := map[string]string{}
	for _, name := range order {
		s[name] = strings.Repeat(name+" step explained in enough words to stand alone. ", 6)
	}
	return s, order
}

func mustBuild(t *testing.T, chunks []knowledgeChunk, prev *ragIndex, emb ragEmbedder) (*ragIndex, ragBuildStats) {
	t.Helper()
	idx, st, err := buildRAGIndex(chunks, prev, emb)
	if err != nil {
		t.Fatalf("build: %v", err)
	}
	return idx, st
}

func TestRAGIndexFakeEmbedderIsDeterministicAndNormalised(t *testing.T) {
	f := &fakeEmbedder{dims: 384}
	a, _ := f.Embed([]string{"hello", "world"})
	b, _ := f.Embed([]string{"hello"})
	if !reflect.DeepEqual(a[0], b[0]) {
		t.Fatal("same text gave different vectors")
	}
	if reflect.DeepEqual(a[0], a[1]) {
		t.Fatal("different texts gave the same vector")
	}
	if len(a[0]) != 384 || math.Abs(vectorNorm(a[0])-1) > 1e-5 {
		t.Fatalf("len %d norm %f, want 384 and 1", len(a[0]), vectorNorm(a[0]))
	}
}

func TestRAGIndexSecondBuildReusesEverything(t *testing.T) {
	s, order := sampleSections()
	chunks := chunkFile("docs/guide.md", sampleDoc(s, order))
	if len(chunks) != 4 {
		t.Fatalf("want 4 chunks, got %d", len(chunks))
	}
	f := &fakeEmbedder{dims: 16}
	first, st := mustBuild(t, chunks, nil, f)
	if st.Embedded != 4 || st.Reused != 0 || st.FullRebuild {
		t.Fatalf("first build: %+v", st)
	}
	f2 := &fakeEmbedder{dims: 16}
	second, st := mustBuild(t, chunks, first, f2)
	if st.Embedded != 0 || st.Reused != 4 || st.Removed != 0 || f2.calls != 0 {
		t.Fatalf("second build: %+v, embed calls %d", st, f2.calls)
	}
	a, _ := encodeRAGIndex(first)
	b, _ := encodeRAGIndex(second)
	if !bytes.Equal(a, b) {
		t.Fatal("second build produced different bytes")
	}
}

func TestRAGIndexReembedsOnlyChangedChunks(t *testing.T) {
	s, order := sampleSections()
	prev, _ := mustBuild(t, chunkFile("docs/guide.md", sampleDoc(s, order)), nil, &fakeEmbedder{dims: 16})

	// Edit one section, drop one, add one.
	s["Run"] = strings.Repeat("Run it differently now, with new words in it. ", 6)
	s["Upgrade"] = strings.Repeat("Upgrade steps written out in full sentences. ", 6)
	order = []string{"Install", "Configure", "Run", "Upgrade"}
	f := &fakeEmbedder{dims: 16}
	next, st := mustBuild(t, chunkFile("docs/guide.md", sampleDoc(s, order)), prev, f)
	if st.Embedded != 2 || st.Reused != 2 || st.Removed != 1 || f.texts != 2 {
		t.Fatalf("want 2 embedded (Run, Upgrade), 2 reused, 1 removed; got %+v, texts %d", st, f.texts)
	}
	byID := map[string][]float32{}
	for _, e := range prev.Chunks {
		byID[e.ID] = e.Vector
	}
	for _, e := range next.Chunks {
		old, existed := byID[e.ID]
		changed := e.Heading == "Guide > Run" || e.Heading == "Guide > Upgrade"
		if !changed && !reflect.DeepEqual(old, e.Vector) {
			t.Fatalf("%s: unchanged chunk got a new vector", e.ID)
		}
		if changed && existed && reflect.DeepEqual(old, e.Vector) {
			t.Fatalf("%s: changed chunk kept its old vector", e.ID)
		}
	}
}

func TestRAGIndexModelChangeForcesFullRebuild(t *testing.T) {
	s, order := sampleSections()
	chunks := chunkFile("docs/guide.md", sampleDoc(s, order))
	prev, _ := mustBuild(t, chunks, nil, &fakeEmbedder{dims: 8})
	next, st := mustBuild(t, chunks, prev, &fakeEmbedder{dims: 16})
	if !st.FullRebuild || st.Embedded != 4 || st.Reused != 0 || next.Dims != 16 {
		t.Fatalf("want full rebuild at 16 dims, got %+v dims %d", st, next.Dims)
	}
}

func TestRAGIndexRejectsBadEmbedderOutput(t *testing.T) {
	s, order := sampleSections()
	chunks := chunkFile("docs/guide.md", sampleDoc(s, order))
	for _, mode := range []string{"error", "count", "dims", "nan"} {
		if _, _, err := buildRAGIndex(chunks, nil, badEmbedder{mode: mode}); err == nil {
			t.Fatalf("mode %s: want an error", mode)
		}
	}
	dup := []knowledgeChunk{chunks[0], chunks[0]}
	if _, _, err := buildRAGIndex(dup, nil, &fakeEmbedder{dims: 4}); err == nil {
		t.Fatal("duplicate chunk IDs: want an error")
	}
}

func TestRAGIndexWriteLoadAndNoopWrite(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "sub", "knowledge-index.json")
	if idx, err := loadRAGIndex(p); idx != nil || err != nil {
		t.Fatalf("missing file: got %v, %v; want nil, nil", idx, err)
	}
	s, order := sampleSections()
	idx, _ := mustBuild(t, chunkFile("docs/guide.md", sampleDoc(s, order)), nil, &fakeEmbedder{dims: 16})
	changed, sum1, err := writeRAGIndex(p, idx)
	if err != nil || !changed {
		t.Fatalf("first write: changed=%v err=%v", changed, err)
	}
	info1, _ := os.Stat(p)
	time.Sleep(20 * time.Millisecond)
	changed, sum2, err := writeRAGIndex(p, idx)
	if err != nil || changed || sum1 != sum2 {
		t.Fatalf("second write: changed=%v err=%v sums %s %s", changed, err, sum1, sum2)
	}
	info2, _ := os.Stat(p)
	if !info1.ModTime().Equal(info2.ModTime()) {
		t.Fatal("no-op write touched the file")
	}
	got, err := loadRAGIndex(p)
	if err != nil || !reflect.DeepEqual(got, idx) {
		t.Fatalf("round trip: err=%v equal=%v", err, reflect.DeepEqual(got, idx))
	}
	if left, _ := filepath.Glob(filepath.Join(dir, "sub", ".rag-index-*.tmp")); len(left) != 0 {
		t.Fatalf("temp files left behind: %v", left)
	}

	bad := map[string]string{
		"version": strings.Replace(string(mustEncode(t, idx)), `"version":1`, `"version":99`, 1),
		"dims":    strings.Replace(string(mustEncode(t, idx)), `"dims":16`, `"dims":15`, 1),
		"json":    "{not json",
	}
	for name, content := range bad {
		bp := filepath.Join(dir, name+".json")
		if err := os.WriteFile(bp, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		if _, err := loadRAGIndex(bp); err == nil {
			t.Fatalf("%s: want a load error", name)
		}
	}
}

func mustEncode(t *testing.T, idx *ragIndex) []byte {
	t.Helper()
	b, err := encodeRAGIndex(idx)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestRAGIndexNearestFindsItself(t *testing.T) {
	s, order := sampleSections()
	idx, _ := mustBuild(t, chunkFile("docs/guide.md", sampleDoc(s, order)), nil, &fakeEmbedder{dims: 64})
	for i, e := range idx.Chunks {
		hits, err := idx.nearest(e.Vector, 2)
		if err != nil || len(hits) != 2 || hits[0].Index != i || math.Abs(hits[0].Score-1) > 1e-5 || hits[1].Score > hits[0].Score {
			t.Fatalf("chunk %d: hits %+v err %v", i, hits, err)
		}
	}
	if hits, _ := idx.nearest(idx.Chunks[0].Vector, 99); len(hits) != len(idx.Chunks) {
		t.Fatalf("k larger than index: got %d hits", len(hits))
	}
	if _, err := idx.nearest([]float32{1, 2}, 1); err == nil {
		t.Fatal("wrong query size: want an error")
	}
	if _, err := idx.nearest(make([]float32, 64), 1); err == nil {
		t.Fatal("zero query: want an error")
	}
}

// bundleChunks chunks every file in knowledge/manifest.txt, as the deployed
// index will.
func bundleChunks(t *testing.T) []knowledgeChunk {
	t.Helper()
	repoRoot := filepath.Clean(filepath.Join("..", "..", ".."))
	var chunks []knowledgeChunk
	for _, entry := range readManifest(t, repoRoot) {
		data, err := os.ReadFile(filepath.Join(repoRoot, filepath.FromSlash(entry)))
		if err != nil {
			continue // missing files are reported by the retrieval harness
		}
		chunks = append(chunks, chunkFile(entry, string(data))...)
	}
	return chunks
}

// TestRAGIndexKnowledgeBundleRebuildIsNoop is the step 2.3 gate inside the
// normal test suite: build the real bundle twice; the second build embeds
// nothing and writes nothing.
func TestRAGIndexKnowledgeBundleRebuildIsNoop(t *testing.T) {
	chunks := bundleChunks(t)
	if len(chunks) == 0 {
		t.Fatal("no chunks from the knowledge bundle")
	}
	p := filepath.Join(t.TempDir(), "knowledge-index.json")
	first, st := mustBuild(t, chunks, nil, &fakeEmbedder{dims: 384})
	if st.Embedded != len(chunks) {
		t.Fatalf("first build: %+v", st)
	}
	if changed, _, err := writeRAGIndex(p, first); err != nil || !changed {
		t.Fatalf("first write: changed=%v err=%v", changed, err)
	}
	prev, err := loadRAGIndex(p)
	if err != nil {
		t.Fatal(err)
	}
	f := &fakeEmbedder{dims: 384}
	second, st := mustBuild(t, chunks, prev, f)
	if st.Embedded != 0 || st.Reused != len(chunks) || f.calls != 0 {
		t.Fatalf("second build: %+v, embed calls %d", st, f.calls)
	}
	if changed, _, err := writeRAGIndex(p, second); err != nil || changed {
		t.Fatalf("second write: changed=%v err=%v", changed, err)
	}
}

// TestRAGIndexBuild builds the index file for tools/rag-index-build.sh. It is
// skipped unless RAG_INDEX_OUT names the output file. It prints one line that
// starts with RAG_INDEX_RESULT for the script to read.
func TestRAGIndexBuild(t *testing.T) {
	out := strings.TrimSpace(os.Getenv("RAG_INDEX_OUT"))
	if out == "" {
		t.Skip("set RAG_INDEX_OUT=<file> to build the index (tools/rag-index-build.sh)")
	}
	chunks := bundleChunks(t)
	prev, err := loadRAGIndex(out)
	if err != nil {
		t.Logf("previous index not usable (%v): building from scratch", err)
		prev = nil
	}
	// RAG_EMBED_URL set: the real model through TEI (step 2.4). Unset: the
	// offline fake embedder.
	var emb ragEmbedder = &fakeEmbedder{dims: 384}
	if u := strings.TrimSpace(os.Getenv("RAG_EMBED_URL")); u != "" {
		tei, err := connectTEIEmbedder(u, teiDefaultModel, teiDefaultDims, 120*time.Second)
		if err != nil {
			t.Fatalf("embedding service: %v", err)
		}
		emb = tei
	}
	started := time.Now()
	idx, st, err := buildRAGIndex(chunks, prev, emb)
	if err != nil {
		t.Fatalf("build: %v", err)
	}
	changed, sum, err := writeRAGIndex(out, idx)
	if err != nil {
		t.Fatalf("write %s: %v", out, err)
	}
	buildMs := time.Since(started).Milliseconds()
	info, err := os.Stat(out)
	if err != nil {
		t.Fatal(err)
	}
	q, err := emb.Embed([]string{chunks[0].EmbedText()})
	if err != nil {
		t.Fatalf("embed search query: %v", err)
	}
	searchStart := time.Now()
	hits, err := idx.nearest(q[0], 5)
	searchUs := time.Since(searchStart).Microseconds()
	if err != nil || len(hits) == 0 || idx.Chunks[hits[0].Index].ID != chunks[0].ID {
		t.Fatalf("search self-check failed: %+v %v", hits, err)
	}
	t.Logf("RAG_INDEX_RESULT model=%s dims=%d chunks=%d embedded=%d reused=%d removed=%d full_rebuild=%v written=%v bytes=%d sha256=%s build_ms=%d search_us=%d",
		idx.Model, idx.Dims, st.Chunks, st.Embedded, st.Reused, st.Removed, st.FullRebuild, changed, info.Size(), sum,
		buildMs, searchUs)
}
