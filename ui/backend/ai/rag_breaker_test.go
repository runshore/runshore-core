package ai

import (
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// RunShore 2 r5 phase 4: a failing or hung embedding service must cost one
// short wait, not one per question, and must recover by itself.

func breakerIndex(t *testing.T, model string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "knowledge-index.json")
	idx := &ragIndex{
		Format: ragIndexFormat, Version: ragIndexVersion, Model: model, Dims: 2, ChunkMin: 200, ChunkMax: 1500,
		Chunks: []ragIndexEntry{{ID: "docs/a.md#a#0", Source: "docs/a.md", Hash: strings.Repeat("a", 64), Text: "alpha", Vector: []float32{1, 0}}},
	}
	if _, _, err := writeRAGIndex(path, idx); err != nil {
		t.Fatal(err)
	}
	t.Setenv("RAG_INDEX_PATH", path)
	t.Setenv("RAG_QUERY_EMBED_URL", "")
	t.Setenv("RAG_EMBED_URL", "")
}

func TestRAGBreakerHungServiceCostsOneTimeoutThenNothing(t *testing.T) {
	var hits atomic.Int32
	release := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits.Add(1)
		select { // accepts the connection and never answers
		case <-release:
		case <-r.Context().Done():
		}
	}))
	defer srv.Close()
	defer close(release)
	breakerIndex(t, teiDefaultModel)
	t.Setenv("RAG_QUERY_EMBED_URL", srv.URL)

	now := time.Now()
	rt := newRAGRuntime()
	rt.clock = func() time.Time { return now }
	rt.queryTimeout = 300 * time.Millisecond

	start := time.Now()
	if _, err := rt.vectorSearch("q", 3); err == nil {
		t.Fatal("a hung service must produce an error")
	}
	first := time.Since(start)
	if first < 250*time.Millisecond || first > 2*time.Second {
		t.Fatalf("first failure took %s; expected about the 300ms timeout", first)
	}
	for i := 0; i < 5; i++ {
		start = time.Now()
		_, err := rt.vectorSearch("q", 3)
		if err == nil || !strings.Contains(err.Error(), "paused") {
			t.Fatalf("call %d: expected the paused error, got %v", i, err)
		}
		if d := time.Since(start); d > 50*time.Millisecond {
			t.Fatalf("call %d took %s while paused; must be immediate", i, d)
		}
	}
	if hits.Load() != 1 {
		t.Fatalf("the service was contacted %d times; want 1 while paused", hits.Load())
	}

	now = now.Add(ragBreakerCooldown + time.Second) // cooldown over: one new attempt
	if _, err := rt.vectorSearch("q", 3); err == nil || strings.Contains(err.Error(), "paused") {
		t.Fatalf("after the cooldown a real attempt was expected, got %v", err)
	}
	if hits.Load() != 2 {
		t.Fatalf("after the cooldown the service was contacted %d times; want 2", hits.Load())
	}
}

func TestRAGBreakerRecoversWhenServiceReturns(t *testing.T) {
	model := teiDefaultModel + "@t"
	breakerIndex(t, model)
	now := time.Now()
	rt := newRAGRuntime()
	rt.clock = func() time.Time { return now }
	up := false
	rt.newEmbedder = func(string, int, time.Duration) (ragEmbedder, error) {
		if !up {
			return nil, &testNetErr{"connection refused"}
		}
		return &ragTestEmbedder{model: model, dims: 2, vectors: [][]float32{{1, 0}}}, nil
	}
	if _, err := rt.vectorSearch("q", 3); err == nil {
		t.Fatal("service is down: expected an error")
	}
	up = true
	if _, err := rt.vectorSearch("q", 3); err == nil || !strings.Contains(err.Error(), "paused") {
		t.Fatalf("still inside the cooldown: expected paused, got %v", err)
	}
	now = now.Add(ragBreakerCooldown + time.Second)
	res, err := rt.vectorSearch("q", 3)
	if err != nil || len(res) != 1 {
		t.Fatalf("service is back: expected a result, got %v %v", res, err)
	}
	if _, err := rt.vectorSearch("q", 3); err != nil {
		t.Fatalf("breaker must stay closed after recovery: %v", err)
	}
}

func TestRAGBreakerIgnoresIndexProblems(t *testing.T) {
	t.Setenv("RAG_INDEX_PATH", filepath.Join(t.TempDir(), "missing.json"))
	rt := newRAGRuntime()
	for i := 0; i < 2; i++ {
		if _, err := rt.vectorSearch("q", 3); err == nil || strings.Contains(err.Error(), "paused") {
			t.Fatalf("a missing index is not a service failure: %v", err)
		}
	}
}

type testNetErr struct{ s string }

func (e *testNetErr) Error() string { return e.s }
