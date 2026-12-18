package ai

// rag_runtime.go connects the existing M2 vector index and TEI client to the
// query path. The index is a generated, git-ignored artifact; it is loaded from
// the repository runtime, not rebuilt for each Ask AI request.

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const (
	ragQueryTimeout       = 10 * time.Second
	ragMaxIndexBytes      = 64 << 20
	ragDefaultTEIEndpoint = "http://127.0.0.1:18080"
	ragVectorCandidates   = 20
)

type ragRuntime struct {
	mu sync.Mutex

	indexPath    string
	index        *ragIndex
	indexModTime time.Time
	indexSize    int64
	embedder     ragEmbedder

	newEmbedder func(baseURL string, dims int, timeout time.Duration) (ragEmbedder, error)
}

func newRAGRuntime() *ragRuntime {
	return &ragRuntime{
		newEmbedder: func(baseURL string, dims int, timeout time.Duration) (ragEmbedder, error) {
			return connectTEIEmbedder(baseURL, teiDefaultModel, dims, timeout)
		},
	}
}

func (r *ragRuntime) resolveIndexPath() (string, error) {
	if configured := strings.TrimSpace(os.Getenv("RAG_INDEX_PATH")); configured != "" {
		path := configured
		if !filepath.IsAbs(path) {
			wd, err := os.Getwd()
			if err != nil {
				return "", fmt.Errorf("resolve RAG_INDEX_PATH: %w", err)
			}
			path = filepath.Join(wd, path)
		}
		return filepath.Clean(path), nil
	}

	wd, err := os.Getwd()
	if err != nil {
		return "", fmt.Errorf("find RAG index from working directory: %w", err)
	}
	for depth := 0; depth < 8; depth++ {
		candidate := filepath.Join(wd, "rag", "index", "knowledge-index.json")
		if info, statErr := os.Stat(candidate); statErr == nil && info.Mode().IsRegular() {
			return candidate, nil
		}
		parent := filepath.Dir(wd)
		if parent == wd {
			break
		}
		wd = parent
	}
	return "", fmt.Errorf("RAG index not found; expected rag/index/knowledge-index.json above the backend working directory or set RAG_INDEX_PATH")
}

func (r *ragRuntime) loadIndex() (*ragIndex, error) {
	path, err := r.resolveIndexPath()
	if err != nil {
		return nil, err
	}
	info, err := os.Stat(path)
	if err != nil {
		return nil, fmt.Errorf("stat RAG index %s: %w", path, err)
	}
	if !info.Mode().IsRegular() {
		return nil, fmt.Errorf("RAG index %s is not a regular file", path)
	}
	if info.Size() <= 0 || info.Size() > ragMaxIndexBytes {
		return nil, fmt.Errorf("RAG index size %d bytes is outside the allowed range (1..%d)", info.Size(), ragMaxIndexBytes)
	}

	r.mu.Lock()
	defer r.mu.Unlock()
	if r.index != nil && r.indexPath == path && r.indexSize == info.Size() && r.indexModTime.Equal(info.ModTime()) {
		return r.index, nil
	}

	idx, err := loadRAGIndex(path)
	if err != nil {
		return nil, fmt.Errorf("load RAG index: %w", err)
	}
	if idx == nil {
		return nil, fmt.Errorf("RAG index does not exist at %s", path)
	}
	if idx.Model == "" || idx.Dims <= 0 || len(idx.Chunks) == 0 {
		return nil, fmt.Errorf("RAG index has no usable model, dimensions or chunks")
	}

	r.indexPath = path
	r.index = idx
	r.indexSize = info.Size()
	r.indexModTime = info.ModTime()
	// A replaced index may have been built with a different model revision.
	// Do not reuse an embedder that was validated against the old index.
	if r.embedder != nil && (r.embedder.Model() != idx.Model || r.embedder.Dims() != idx.Dims) {
		r.embedder = nil
	}
	return idx, nil
}

func queryEmbedURL() string {
	if v := strings.TrimSpace(os.Getenv("RAG_QUERY_EMBED_URL")); v != "" {
		return v
	}
	if v := strings.TrimSpace(os.Getenv("RAG_EMBED_URL")); v != "" {
		return v
	}
	return ragDefaultTEIEndpoint
}

func (r *ragRuntime) getEmbedder(idx *ragIndex) (ragEmbedder, error) {
	r.mu.Lock()
	defer r.mu.Unlock()

	if r.embedder != nil {
		if r.embedder.Model() != idx.Model || r.embedder.Dims() != idx.Dims {
			return nil, fmt.Errorf("cached TEI identity %s/%d does not match index %s/%d", r.embedder.Model(), r.embedder.Dims(), idx.Model, idx.Dims)
		}
		return r.embedder, nil
	}
	factory := r.newEmbedder
	if factory == nil {
		factory = func(baseURL string, dims int, timeout time.Duration) (ragEmbedder, error) {
			return connectTEIEmbedder(baseURL, teiDefaultModel, dims, timeout)
		}
	}
	emb, err := factory(queryEmbedURL(), idx.Dims, ragQueryTimeout)
	if err != nil {
		return nil, fmt.Errorf("connect to RAG embedding service: %w", err)
	}
	if emb.Model() != idx.Model || emb.Dims() != idx.Dims {
		return nil, fmt.Errorf("embedding service identity %s/%d does not match index %s/%d", emb.Model(), emb.Dims(), idx.Model, idx.Dims)
	}
	r.embedder = emb
	return emb, nil
}

func (r *ragRuntime) vectorSearch(query string, limit int) ([]ragSearchResult, error) {
	return r.vectorSearchForDatabase(query, "", limit)
}

func (r *ragRuntime) vectorSearchForDatabase(query, database string, limit int) ([]ragSearchResult, error) {
	query = strings.TrimSpace(query)
	if query == "" {
		return nil, fmt.Errorf("RAG query is empty")
	}
	idx, err := r.loadIndex()
	if err != nil {
		return nil, err
	}
	emb, err := r.getEmbedder(idx)
	if err != nil {
		return nil, err
	}
	vectors, err := emb.Embed([]string{query})
	if err != nil {
		return nil, fmt.Errorf("embed RAG query: %w", err)
	}
	if len(vectors) != 1 {
		return nil, fmt.Errorf("embedding service returned %d vectors for one query", len(vectors))
	}
	if err := checkRAGVector(vectors[0], idx.Dims); err != nil {
		return nil, fmt.Errorf("invalid RAG query vector: %w", err)
	}
	hits, err := idx.nearestFiltered(vectors[0], limit, func(chunk ragIndexEntry) bool {
		return ragChunkMatchesDatabase(database, chunk)
	})
	if err != nil {
		return nil, fmt.Errorf("search RAG vector index: %w", err)
	}
	results := make([]ragSearchResult, 0, len(hits))
	for rank, hit := range hits {
		if hit.Index < 0 || hit.Index >= len(idx.Chunks) {
			continue
		}
		chunk := idx.Chunks[hit.Index]
		results = append(results, ragSearchResult{
			SourceType:   "knowledge_chunk",
			File:         chunk.Source,
			Heading:      chunk.Heading,
			LineStart:    chunk.LineStart,
			LineEnd:      chunk.LineEnd,
			Text:         scrubString(chunk.Text),
			VectorRank:   rank + 1,
			VectorScore:  hit.Score,
			IndexChunkID: chunk.ID,
		})
	}
	return results, nil
}
