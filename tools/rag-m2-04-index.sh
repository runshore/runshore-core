#!/usr/bin/env bash
# rag-m2-04-index.sh - RunShore RAG M2, step 2.3: index file format + incremental index builder.
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd, branch work/containerd-runtime.
# WHAT IT DOES:
#   1. Read-only checks: chunker API present (chunkFile, knowledgeChunk, EmbedText, readManifest),
#      no name clash with existing code, rag/index/ is git-ignored.
#   2. Adds ui/backend/ai/index.go (index format, incremental build, atomic write, in-memory search)
#      and ui/backend/ai/index_test.go (tests + the test-only fake embedder), and the reusable
#      tools/rag-index-build.sh. Ask AI behaviour does not change (nothing calls index.go yet).
#   3. Runs gofmt, go vet, go test ./ai/, go build and the full go test ./... . Any failure:
#      every file is restored from backup (or removed) and nothing is committed.
#   4. Gate: moves any old index aside, builds from clean (all chunks embedded), builds again
#      (0 embedded, file not rewritten, same sha256). Gate failure: rolled back as in 3.
#   5. Writes docs/ai/retrieval/m2-index-format.md and commits the 5 files (local, no push).
#      The index file itself (rag/index/knowledge-index.json) is git-ignored and never committed.
# Every command is printed with "$ " before it runs. No secrets are read or printed.
set -u -o pipefail
REPO="${REPO:-$HOME/runshore-v2-containerd}"
BACKEND="$REPO/ui/backend"
AIDIR="$BACKEND/ai"
IDX="$AIDIR/index.go"
IDXT="$AIDIR/index_test.go"
TOOL="$REPO/tools/rag-index-build.sh"
DOC="$REPO/docs/ai/retrieval/m2-index-format.md"
OUTREL="rag/index/knowledge-index.json"
OUT="$REPO/$OUTREL"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/m2-04-index.log"
TS="$(date +%Y%m%d-%H%M%S)"
BK="$LOGDIR/backups/$TS"
SELF_DEST="$REPO/tools/rag-m2-04-index.sh"
AUTHOR_NAME="RunShore"
AUTHOR_EMAIL="linick@runshore.co.uk"
say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }
g()   { git -C "$REPO" "$@"; }
field() { printf '%s\n' "$2" | sed -n "s/.* $1=\([^ ]*\).*/\1/p"; }
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }
mtime() { if stat -c %Y "$1" >/dev/null 2>&1; then stat -c %Y "$1"; else stat -f %m "$1"; fi; }

echo "RunShore RAG M2 - step 2.3: index format + incremental index builder"
echo "Run on: Mac. Repo: $REPO"
echo "Adds:   ui/backend/ai/index.go, ui/backend/ai/index_test.go, tools/rag-index-build.sh,"
echo "        docs/ai/retrieval/m2-index-format.md (+ this script in tools/)"
echo "Builds: $OUTREL (git-ignored, not committed). Ask AI behaviour: unchanged."
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
BRANCH="$(g rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" = "work/containerd-runtime" ] || { echo "ERROR: on branch '$BRANCH', expected work/containerd-runtime. Nothing done."; exit 1; }
command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on PATH. Nothing done."; exit 1; }
printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
read -r ans
[ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }
mkdir -p "$LOGDIR" "$BK" "$REPO/tools" "$REPO/docs/ai/retrieval"
exec > >(tee "$LOG") 2>&1
SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then
  cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"
fi
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
finish_clip() { command -v pbcopy >/dev/null 2>&1 && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard - paste it into the chat.)"; }; }

say "1. Inspect (read-only): chunker API, name clashes, ignore rule"
run "go version"
MISSING=""
grep -q 'func chunkFile(source, text string) \[\]knowledgeChunk' "$AIDIR/chunk.go" 2>/dev/null || MISSING="$MISSING chunkFile"
grep -q 'type knowledgeChunk struct' "$AIDIR/chunk.go" 2>/dev/null || MISSING="$MISSING knowledgeChunk"
grep -q 'func (c knowledgeChunk) EmbedText() string' "$AIDIR/chunk.go" 2>/dev/null || MISSING="$MISSING EmbedText"
grep -q 'func readManifest(t \*testing.T, repoRoot string) \[\]string' "$AIDIR/retrieval_eval_test.go" 2>/dev/null || MISSING="$MISSING readManifest"
if [ -n "$MISSING" ]; then echo "ERROR: expected code not found:$MISSING. Nothing changed."; finish_clip; exit 1; fi
echo "Chunker API present: chunkFile, knowledgeChunk, EmbedText, readManifest."
CLASH="$(grep -l -E 'type (ragIndex|ragIndexEntry|ragEmbedder|ragBuildStats|ragHit|fakeEmbedder|badEmbedder) |func (buildRAGIndex|checkRAGVector|loadRAGIndex|encodeRAGIndex|writeRAGIndex|vectorNorm|sampleDoc|sampleSections|mustBuild|mustEncode|bundleChunks)\(|ragIndexFormat|ragEmbedBatch' "$AIDIR"/*.go 2>/dev/null | grep -v -E '/index(_test)?\.go$' || true)"
if [ -n "$CLASH" ]; then echo "ERROR: these files already define index names: $CLASH"; echo "Nothing changed."; finish_clip; exit 1; fi
echo "No clash."
run "git -C '$REPO' check-ignore -v '$OUTREL'" || { echo "ERROR: $OUTREL is not git-ignored. Nothing changed."; finish_clip; exit 1; }
run "git -C '$REPO' status --short -- ui/backend/ai tools docs/ai | head -20"

say "2. Write the new files (backup first; skip if identical)"
cat > "$STAGE/index.go" <<'GOEOF'
package ai

// index.go - RunShore RAG M2 (ADR-003), step 2.3: the vector index file.
//
// This file is NOT used by Ask AI yet. search_runbooks and knowledge.go are
// unchanged, so Ask AI behaviour does not change. Hybrid search (M3) will load
// the index and call nearest().
//
// The index is one JSON file: a small header (format, version, model, vector
// size) and one entry per chunk (ID, source, line range, hash, text, vector).
// There is no database and no new dependency: the whole file is loaded into
// memory and searched by brute force, which is fast for a corpus of a few
// hundred chunks.
//
// Rebuilds are incremental. A chunk whose Hash (SHA-256 of its EmbedText) is
// already in the previous index keeps its vector; only new or changed chunks
// are sent to the embedder. If the previous index was built with a different
// model or vector size, every chunk is embedded again. The file is written
// atomically and only when its bytes change, so a rebuild with no source
// changes embeds nothing and leaves the file untouched.

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"math"
	"os"
	"path/filepath"
	"sort"
)

const (
	ragIndexFormat  = "runshore-rag-index"
	ragIndexVersion = 1
	// ragEmbedBatch: chunks sent to the embedder per request.
	ragEmbedBatch = 32
)

// ragIndex is the whole index file.
type ragIndex struct {
	Format   string          `json:"format"`
	Version  int             `json:"version"`
	Model    string          `json:"model"`
	Dims     int             `json:"dims"`
	ChunkMin int             `json:"chunk_min_chars"`
	ChunkMax int             `json:"chunk_max_chars"`
	Chunks   []ragIndexEntry `json:"chunks"`
}

// ragIndexEntry is one chunk and its vector.
type ragIndexEntry struct {
	ID        string    `json:"id"`
	Source    string    `json:"source"`
	Heading   string    `json:"heading,omitempty"`
	LineStart int       `json:"line_start"`
	LineEnd   int       `json:"line_end"`
	Hash      string    `json:"hash"`
	Text      string    `json:"text"`
	Vector    []float32 `json:"vector"`
}

// ragEmbedder turns texts into vectors. The real one (step 2.4) calls the
// Text Embeddings Inference pod; tests use a deterministic fake.
type ragEmbedder interface {
	Model() string
	Dims() int
	Embed(texts []string) ([][]float32, error)
}

// ragBuildStats says what a build did.
type ragBuildStats struct {
	Chunks      int  // chunks in the new index
	Embedded    int  // chunks sent to the embedder
	Reused      int  // chunks whose vector came from the previous index
	Removed     int  // chunk IDs in the previous index but not in the new one
	FullRebuild bool // previous index existed but used another model or size
}

// buildRAGIndex builds the index for chunks, reusing vectors from prev (which
// may be nil) for chunks whose Hash is unchanged.
func buildRAGIndex(chunks []knowledgeChunk, prev *ragIndex, emb ragEmbedder) (*ragIndex, ragBuildStats, error) {
	st := ragBuildStats{Chunks: len(chunks)}
	if emb.Dims() <= 0 {
		return nil, st, fmt.Errorf("embedder %s reports %d dimensions", emb.Model(), emb.Dims())
	}
	idx := &ragIndex{
		Format:   ragIndexFormat,
		Version:  ragIndexVersion,
		Model:    emb.Model(),
		Dims:     emb.Dims(),
		ChunkMin: chunkMinChars,
		ChunkMax: chunkMaxChars,
		Chunks:   make([]ragIndexEntry, len(chunks)),
	}

	reuse := map[string][]float32{}
	if prev != nil {
		if prev.Format == ragIndexFormat && prev.Version == ragIndexVersion && prev.Model == emb.Model() && prev.Dims == emb.Dims() {
			for _, e := range prev.Chunks {
				reuse[e.Hash] = e.Vector
			}
		} else {
			st.FullRebuild = true
		}
	}

	seen := make(map[string]bool, len(chunks))
	var todo []int
	for i, c := range chunks {
		if seen[c.ID] {
			return nil, st, fmt.Errorf("duplicate chunk ID %s", c.ID)
		}
		seen[c.ID] = true
		idx.Chunks[i] = ragIndexEntry{
			ID: c.ID, Source: c.Source, Heading: c.Heading,
			LineStart: c.LineStart, LineEnd: c.LineEnd, Hash: c.Hash, Text: c.Text,
		}
		if v, ok := reuse[c.Hash]; ok {
			idx.Chunks[i].Vector = append([]float32(nil), v...)
			st.Reused++
		} else {
			todo = append(todo, i)
		}
	}

	for start := 0; start < len(todo); start += ragEmbedBatch {
		end := min(start+ragEmbedBatch, len(todo))
		texts := make([]string, 0, end-start)
		for _, i := range todo[start:end] {
			texts = append(texts, chunks[i].EmbedText())
		}
		vecs, err := emb.Embed(texts)
		if err != nil {
			return nil, st, fmt.Errorf("embed %d chunks with %s: %w", len(texts), emb.Model(), err)
		}
		if len(vecs) != len(texts) {
			return nil, st, fmt.Errorf("embedder %s returned %d vectors for %d texts", emb.Model(), len(vecs), len(texts))
		}
		for j, i := range todo[start:end] {
			if err := checkRAGVector(vecs[j], idx.Dims); err != nil {
				return nil, st, fmt.Errorf("chunk %s: %w", chunks[i].ID, err)
			}
			idx.Chunks[i].Vector = vecs[j]
		}
	}
	st.Embedded = len(todo)

	if prev != nil {
		for _, e := range prev.Chunks {
			if !seen[e.ID] {
				st.Removed++
			}
		}
	}
	return idx, st, nil
}

func checkRAGVector(v []float32, dims int) error {
	if len(v) != dims {
		return fmt.Errorf("vector has %d dimensions, want %d", len(v), dims)
	}
	for _, x := range v {
		if math.IsNaN(float64(x)) || math.IsInf(float64(x), 0) {
			return errors.New("vector contains NaN or Inf")
		}
	}
	return nil
}

// validate checks a loaded index before it is used or reused.
func (x *ragIndex) validate() error {
	if x.Format != ragIndexFormat {
		return fmt.Errorf("format %q, want %q", x.Format, ragIndexFormat)
	}
	if x.Version != ragIndexVersion {
		return fmt.Errorf("index version %d, this build reads version %d", x.Version, ragIndexVersion)
	}
	if x.Dims <= 0 || x.Model == "" {
		return fmt.Errorf("bad header: model %q, dims %d", x.Model, x.Dims)
	}
	ids := make(map[string]bool, len(x.Chunks))
	for _, e := range x.Chunks {
		if e.ID == "" || ids[e.ID] {
			return fmt.Errorf("empty or duplicate chunk ID %q", e.ID)
		}
		ids[e.ID] = true
		if len(e.Hash) != 64 {
			return fmt.Errorf("chunk %s: bad hash", e.ID)
		}
		if err := checkRAGVector(e.Vector, x.Dims); err != nil {
			return fmt.Errorf("chunk %s: %w", e.ID, err)
		}
	}
	return nil
}

// loadRAGIndex reads and validates an index file. A missing file is not an
// error: it returns nil, nil (first build).
func loadRAGIndex(path string) (*ragIndex, error) {
	data, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var idx ragIndex
	if err := json.Unmarshal(data, &idx); err != nil {
		return nil, fmt.Errorf("parse %s: %w", path, err)
	}
	if err := idx.validate(); err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	return &idx, nil
}

// encodeRAGIndex is the exact file content. It has no timestamps, so the same
// chunks and vectors always give the same bytes.
func encodeRAGIndex(idx *ragIndex) ([]byte, error) {
	data, err := json.Marshal(idx)
	if err != nil {
		return nil, err
	}
	return append(data, '\n'), nil
}

// writeRAGIndex writes the index atomically (temp file + rename in the same
// folder) and only if the bytes differ from what is on disk. It returns
// whether the file changed and the SHA-256 of its content.
func writeRAGIndex(path string, idx *ragIndex) (bool, string, error) {
	data, err := encodeRAGIndex(idx)
	if err != nil {
		return false, "", err
	}
	sum := sha256.Sum256(data)
	hexSum := hex.EncodeToString(sum[:])
	if old, err := os.ReadFile(path); err == nil && bytes.Equal(old, data) {
		return false, hexSum, nil
	}
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return false, "", err
	}
	tmp, err := os.CreateTemp(dir, ".rag-index-*.tmp")
	if err != nil {
		return false, "", err
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName) // no-op after a successful rename
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		return false, "", err
	}
	if err := tmp.Sync(); err != nil {
		tmp.Close()
		return false, "", err
	}
	if err := tmp.Close(); err != nil {
		return false, "", err
	}
	if err := os.Chmod(tmpName, 0o644); err != nil {
		return false, "", err
	}
	if err := os.Rename(tmpName, path); err != nil {
		return false, "", err
	}
	return true, hexSum, nil
}

// ragHit is one search result: the position in Chunks and the cosine score.
type ragHit struct {
	Index int
	Score float64
}

func vectorNorm(v []float32) float64 {
	var s float64
	for _, x := range v {
		s += float64(x) * float64(x)
	}
	return math.Sqrt(s)
}

// nearest returns the k chunks most similar to q (cosine similarity), best
// first; equal scores keep index order so results are deterministic.
func (x *ragIndex) nearest(q []float32, k int) ([]ragHit, error) {
	if len(q) != x.Dims {
		return nil, fmt.Errorf("query has %d dimensions, index has %d", len(q), x.Dims)
	}
	qn := vectorNorm(q)
	if qn == 0 {
		return nil, errors.New("query vector is all zeros")
	}
	hits := make([]ragHit, 0, len(x.Chunks))
	for i, e := range x.Chunks {
		en := vectorNorm(e.Vector)
		if en == 0 {
			continue
		}
		var dot float64
		for j, v := range e.Vector {
			dot += float64(v) * float64(q[j])
		}
		hits = append(hits, ragHit{Index: i, Score: dot / (qn * en)})
	}
	sort.SliceStable(hits, func(a, b int) bool { return hits[a].Score > hits[b].Score })
	if k >= 0 && k < len(hits) {
		hits = hits[:k]
	}
	return hits, nil
}
GOEOF
cat > "$STAGE/index_test.go" <<'GOEOF'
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
	started := time.Now()
	idx, st, err := buildRAGIndex(chunks, prev, &fakeEmbedder{dims: 384})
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
	q, _ := (&fakeEmbedder{dims: 384}).Embed([]string{chunks[0].EmbedText()})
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
GOEOF
cat > "$STAGE/rag-index-build.sh" <<'TOOLEOF'
#!/usr/bin/env bash
# rag-index-build.sh - RunShore RAG: build the vector index of the Ask AI knowledge bundle.
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd (override with REPO=...).
# WHAT IT DOES:
#   1. Chunks every file listed in knowledge/manifest.txt (ui/backend/ai/chunk.go).
#   2. Loads the previous index if there is one and re-embeds ONLY chunks whose hash changed.
#   3. Writes rag/index/knowledge-index.json atomically, and only if its bytes changed.
#      rag/ is git-ignored: the index is a build output and is never committed.
#   Embedder today: fake-sha256-384 (deterministic, offline, vectors have NO meaning).
#   The real model (bge-small-en-v1.5 via TEI) replaces it in RAG M2 step 2.4.
# USAGE:  bash tools/rag-index-build.sh          (asks first, logs, copies output to clipboard)
#         bash tools/rag-index-build.sh --yes    (no prompt, no log, no clipboard: for other scripts)
# The last line printed starts with RAG_INDEX_RESULT (counts, bytes, sha256, timings).
set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
BACKEND="$REPO/ui/backend"
OUT="${RAG_INDEX_OUT:-$REPO/rag/index/knowledge-index.json}"
LOGDIR="$REPO/logs/rag"; LOG="$LOGDIR/index-build.log"
say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }
YES=0; [ "${1:-}" = "--yes" ] && YES=1

echo "RunShore RAG - build the knowledge index. Run on: Mac."
echo "Output: $OUT (git-ignored, not committed). Embedder: fake-sha256-384 until step 2.4."
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on PATH. Nothing done."; exit 1; }
[ -f "$BACKEND/ai/index.go" ] || { echo "ERROR: ui/backend/ai/index.go missing (RAG M2 step 2.3 not applied). Nothing done."; exit 1; }
case "$OUT" in
  "$REPO"/*) git -C "$REPO" check-ignore -q "${OUT#"$REPO"/}" || { echo "ERROR: $OUT is inside the repo but NOT git-ignored. Nothing done."; exit 1; } ;;
esac
if [ "$YES" = 0 ]; then
  printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
  read -r ans; [ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }
  mkdir -p "$LOGDIR"
  exec > >(tee "$LOG") 2>&1
fi
TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT

say "Build (chunk, re-embed changed chunks only, write if changed)"
run "cd '$BACKEND' && RAG_INDEX_OUT='$OUT' go test -count=1 -v -run '^TestRAGIndexBuild\$' ./ai/ > '$TMP' 2>&1"
RC=$?
sed -e 's/^ *//' "$TMP" | grep -v -E '^(=== RUN|PASS$|ok )' | grep -v 'RAG_INDEX_RESULT'
RESULT="$(grep -o 'RAG_INDEX_RESULT.*' "$TMP" | tail -1)"
if [ "$RC" -ne 0 ] || [ -z "$RESULT" ]; then
  echo "FAILED (exit $RC). Full go test output:"; cat "$TMP"
  [ "$YES" = 0 ] && command -v pbcopy >/dev/null 2>&1 && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard - paste it into the chat.)"; }
  exit 1
fi
run "ls -l '$OUT'"
echo "$RESULT"
if [ "$YES" = 0 ]; then
  say "Done. Log: logs/rag/index-build.log"
  command -v pbcopy >/dev/null 2>&1 && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard - paste it into the chat.)"; }
fi
exit 0
TOOLEOF
declare -a NAMES=(index.go index_test.go rag-index-build.sh m2-index-format.md knowledge-index.json)
declare -a DESTS=("$IDX" "$IDXT" "$TOOL" "$DOC" "$OUT")
declare -a EXISTED=()
for i in "${!DESTS[@]}"; do
  if [ -f "${DESTS[$i]}" ]; then EXISTED[$i]=1; cp -p "${DESTS[$i]}" "$BK/${NAMES[$i]}"; else EXISTED[$i]=0; fi
done
echo "Backups (where a file existed): logs/rag/backups/$TS/"
for i in 0 1 2; do
  if cmp -s "$STAGE/${NAMES[$i]}" "${DESTS[$i]}" 2>/dev/null; then echo "${NAMES[$i]}: already up to date."
  else run "cp '$STAGE/${NAMES[$i]}' '${DESTS[$i]}'"; fi
done
run "chmod +x '$TOOL'"

rollback() {
  say "FAILED at: $1 - rolling back"
  for i in "${!DESTS[@]}"; do
    if [ "${EXISTED[$i]}" = 1 ]; then run "cp -p '$BK/${NAMES[$i]}' '${DESTS[$i]}'"; else run "rm -f '${DESTS[$i]}'"; fi
  done
  echo "Rolled back. Nothing committed. Log: $LOG"
  finish_clip
  exit 1
}

say "3. Checks: gofmt, vet, ai tests, build, full test suite"
OUTF="$(cd "$BACKEND" && gofmt -l ai/index.go ai/index_test.go 2>&1)"; RC=$?
printf '$ gofmt -l ai/index.go ai/index_test.go\n%s\n' "${OUTF:-(clean)}"
{ [ $RC -eq 0 ] && [ -z "$OUTF" ]; } || rollback "gofmt"
run "cd '$BACKEND' && go vet ./ai/" || rollback "go vet"
run "cd '$BACKEND' && go test -count=1 -run 'RAGIndex' -v ./ai/ 2>&1 | grep -E '^(--- |ok|FAIL)'" || rollback "index tests"
run "cd '$BACKEND' && go test -count=1 ./ai/" || rollback "go test ./ai/"
run "cd '$BACKEND' && go build ./..." || rollback "go build"
run "cd '$BACKEND' && go test -count=1 ./..." || rollback "go test ./... (full suite)"

say "4. Gate: build from clean, then rebuild must change nothing"
if [ -f "$OUT" ]; then run "rm -f '$OUT'"; echo "(old index kept in logs/rag/backups/$TS/knowledge-index.json)"; fi
run "bash '$TOOL' --yes > '$STAGE/b1.txt' 2>&1"; RC=$?
cat "$STAGE/b1.txt"; [ $RC -eq 0 ] || rollback "first index build"
R1="$(grep -o 'RAG_INDEX_RESULT.*' "$STAGE/b1.txt" | tail -1)"
C1="$(field chunks "$R1")"; E1="$(field embedded "$R1")"; W1="$(field written "$R1")"; S1="$(field sha256 "$R1")"; B1="$(field bytes "$R1")"
{ [ -n "$C1" ] && [ "$C1" -gt 0 ] && [ "$E1" = "$C1" ] && [ "$W1" = "true" ] && [ "$S1" = "$(sha "$OUT")" ]; } \
  || rollback "gate run 1 (want embedded=chunks, written=true, sha matching the file)"
echo "Run 1 OK: $C1 chunks, all $E1 embedded, file written ($B1 bytes)."
M1="$(mtime "$OUT")"
sleep 1
run "bash '$TOOL' --yes > '$STAGE/b2.txt' 2>&1"; RC=$?
cat "$STAGE/b2.txt"; [ $RC -eq 0 ] || rollback "second index build"
R2="$(grep -o 'RAG_INDEX_RESULT.*' "$STAGE/b2.txt" | tail -1)"
{ [ "$(field embedded "$R2")" = 0 ] && [ "$(field reused "$R2")" = "$C1" ] && [ "$(field written "$R2")" = "false" ] \
  && [ "$(field sha256 "$R2")" = "$S1" ] && [ "$(sha "$OUT")" = "$S1" ] && [ "$(mtime "$OUT")" = "$M1" ]; } \
  || rollback "gate run 2 (want embedded=0, reused=$C1, written=false, same sha256 and mtime)"
echo "Run 2 OK: 0 embedded, $C1 reused, file not rewritten (same sha256 and mtime). GATE PASSED."
echo "Timings (this Mac, fake embedder): run 1 build_ms=$(field build_ms "$R1"), run 2 build_ms=$(field build_ms "$R2"), search_us=$(field search_us "$R2")"
run "git -C '$REPO' status --porcelain -- rag | head -5"
[ -z "$(g status --porcelain -- rag)" ] || rollback "index file shows in git status (must be ignored)"

say "5. Write the format note"
cat > "$STAGE/m2-index-format.md" <<'DOCEOF'
# RAG M2 index file format (step 2.3)

Governing doc: ADR-003. Code: `ui/backend/ai/index.go` (tests and fake embedder: `index_test.go`).
Build: `bash tools/rag-index-build.sh` (Mac). Output: `rag/index/knowledge-index.json`, git-ignored, never committed.
Ask AI does not use the index yet; hybrid search behind a flag comes in M3.

## File
One JSON file, no timestamps (the same chunks and vectors always give the same bytes).

| Field | Meaning |
|---|---|
| `format`, `version` | `runshore-rag-index`, `1`. Another version is rejected on load and rebuilt from scratch. |
| `model`, `dims` | Embedder name and vector size. A change re-embeds every chunk. |
| `chunk_min_chars`, `chunk_max_chars` | Chunker limits used (200 / 1500). |
| `chunks[]` | `id`, `source`, `heading`, `line_start`, `line_end`, `hash`, `text`, `vector` (float32 array). |

## Rules
- Incremental: a chunk whose `hash` (SHA-256 of its embed text) is in the previous index keeps its vector; only new or changed chunks go to the embedder, in batches of 32.
- Checked: every vector has `dims` values and no NaN/Inf; IDs are unique; a bad embedder reply stops the build.
- Atomic: written to a temp file in the same folder, then renamed; skipped when the bytes are unchanged.
- Search: the whole file is loaded into memory; cosine similarity by brute force, best first (`nearest`).

## Measured on the knowledge bundle (fake embedder, 384 dims)
| Measure | Value |
|---|---|
| Chunks | @@CHUNKS@@ |
| Index file size | @@BYTES@@ bytes |
| Rebuild with no source change | 0 chunks embedded, file not rewritten |

The fake embedder (`fake-sha256-384`) derives vectors from SHA-256 of the text: deterministic and offline,
but the vectors have no meaning. Step 2.4 swaps in bge-small-en-v1.5 served by TEI; the file format stays the same.
DOCEOF
sed -e "s/@@CHUNKS@@/$C1/" -e "s/@@BYTES@@/$B1/" "$STAGE/m2-index-format.md" > "$STAGE/doc.md"
if cmp -s "$STAGE/doc.md" "$DOC" 2>/dev/null; then echo "m2-index-format.md: already up to date."; else run "cp '$STAGE/doc.md' '$DOC'"; fi

say "6. Scan the new files for secret-like text"
if grep -n -i -E 'AKIA[0-9A-Z]{12,}|BEGIN [A-Z ]*PRIVATE KEY|(password|passwd|secret|api[_-]?key)[[:space:]]*[:=]' "$IDX" "$IDXT" "$TOOL" "$DOC"; then rollback "secret scan"; else echo "clean"; fi

say "7. Commit (checks and gate passed - no second prompt)"
CANDIDATES=(
  "ui/backend/ai/index.go"
  "ui/backend/ai/index_test.go"
  "tools/rag-index-build.sh"
  "tools/rag-m2-04-index.sh"
  "docs/ai/retrieval/m2-index-format.md"
)
TO_COMMIT=()
for p in "${CANDIDATES[@]}"; do
  [ -e "$REPO/$p" ] || continue
  [ -n "$(g status --porcelain -- "$p")" ] && TO_COMMIT+=("$p")
done
if [ "${#TO_COMMIT[@]}" -eq 0 ]; then
  echo "Nothing to commit: everything is already committed."
else
  printf 'RAG M2 step 2.3: index file format + incremental builder (fake embedder, not yet used by Ask AI)\n' > "$STAGE/msg.txt"
  run "git -C '$REPO' add -- ${TO_COMMIT[*]}"
  run "git -C '$REPO' diff --cached --stat -- ${TO_COMMIT[*]}"
  run "git -C '$REPO' -c user.name='$AUTHOR_NAME' -c user.email='$AUTHOR_EMAIL' commit -F '$STAGE/msg.txt' -- ${TO_COMMIT[*]}" \
    || { g reset -q -- "${TO_COMMIT[@]}"; echo "Commit failed. Files are in place; nothing committed."; finish_clip; exit 1; }
  if [ "$(g show --name-only --format= HEAD | sed '/^$/d' | sort)" = "$(printf '%s\n' "${TO_COMMIT[@]}" | sort)" ]; then
    echo "OK: exactly ${#TO_COMMIT[@]} file(s)."
  else
    echo "MISMATCH: commit has unexpected files - undoing the commit (files stay in place)."; g reset --soft HEAD~1; finish_clip; exit 1
  fi
fi
run "git -C '$REPO' log -2 --format='%h %an <%ae> | %s'"
echo "Still staged but NOT committed (left alone):"
run "git -C '$REPO' diff --cached --name-only"
echo "Not pushed. Remote: unchanged."

say "Done. Log: logs/rag/m2-04-index.log"
finish_clip
exit 0
