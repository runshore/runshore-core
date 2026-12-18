package ai

// index.go - RunShore RAG M2 (ADR-003), step 2.3: the vector index file.
//
// rag_runtime.go loads this index for Ask AI query-time vector retrieval. The
// index remains a generated, git-ignored artifact; a missing or invalid index
// causes the configured retrieval path to fall back to lexical search.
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
	return x.nearestFiltered(q, k, nil)
}

func (x *ragIndex) nearestFiltered(q []float32, k int, include func(ragIndexEntry) bool) ([]ragHit, error) {
	if len(q) != x.Dims {
		return nil, fmt.Errorf("query has %d dimensions, index has %d", len(q), x.Dims)
	}
	qn := vectorNorm(q)
	if qn == 0 {
		return nil, errors.New("query vector is all zeros")
	}
	hits := make([]ragHit, 0, len(x.Chunks))
	for i, e := range x.Chunks {
		if include != nil && !include(e) {
			continue
		}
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
