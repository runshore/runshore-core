package ai

import (
	"errors"
	"strings"
	"testing"
	"time"
)

// RunShore 2 r5 phase 8c: the status line tells the truth about which search is used.

func statusRuntime(t *testing.T, model string, factory func(string, int, time.Duration) (ragEmbedder, error)) (*ragRuntime, *time.Time) {
	t.Helper()
	breakerIndex(t, model)
	t.Setenv("RAG_RETRIEVAL_MODE", "")
	now := time.Now()
	rt := newRAGRuntime()
	rt.clock = func() time.Time { return now }
	rt.newEmbedder = factory
	return rt, &now
}

func okEmbedder(model string) func(string, int, time.Duration) (ragEmbedder, error) {
	return func(string, int, time.Duration) (ragEmbedder, error) {
		return &ragTestEmbedder{model: model, dims: 2}, nil
	}
}

func TestSearchStatusMeaningWhenServiceMatchesIndex(t *testing.T) {
	rt, _ := statusRuntime(t, teiDefaultModel, okEmbedder(teiDefaultModel))
	s := rt.searchStatus()
	if s.Search != "meaning" || s.Reason != "ok" || s.Docs != "docs/ask-ai-search.md" {
		t.Fatalf("got %+v", s)
	}
}

func TestSearchStatusKeywordReasons(t *testing.T) {
	down := func(string, int, time.Duration) (ragEmbedder, error) {
		return nil, errors.New("dial tcp 127.0.0.1:18080: connection refused")
	}
	cases := []struct {
		name   string
		model  string
		fact   func(string, int, time.Duration) (ragEmbedder, error)
		prep   func(t *testing.T, rt *ragRuntime)
		reason string
	}{
		{"service off", teiDefaultModel, down, nil, "tei_off"},
		{"service is a different model", teiDefaultModel, okEmbedder("other/model@abc"), nil, "model_mismatch"},
		{"paused after a failure", teiDefaultModel, okEmbedder(teiDefaultModel), func(t *testing.T, rt *ragRuntime) { rt.breakerTrip(errors.New("boom")) }, "paused"},
		{"keyword set by configuration", teiDefaultModel, okEmbedder(teiDefaultModel), func(t *testing.T, rt *ragRuntime) { t.Setenv("RAG_RETRIEVAL_MODE", "lexical") }, "configured_keyword"},
		{"no index file", teiDefaultModel, okEmbedder(teiDefaultModel), func(t *testing.T, rt *ragRuntime) { t.Setenv("RAG_INDEX_PATH", t.TempDir()+"/missing.json") }, "no_index"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			rt, _ := statusRuntime(t, c.model, c.fact)
			if c.prep != nil {
				c.prep(t, rt)
			}
			s := rt.searchStatus()
			if s.Search != "keyword" || s.Reason != c.reason || s.Message == "" {
				t.Fatalf("want keyword/%s, got %+v", c.reason, s)
			}
			// nothing from the machine (address, port, error text, path) may reach the screen
			all := s.Message + s.Reason + s.Docs
			for _, bad := range []string{"127.0.0.1", "18080", "dial", "refused", "/tmp", "boom", ".json"} {
				if strings.Contains(all, bad) {
					t.Fatalf("status leaks %q: %+v", bad, s)
				}
			}
		})
	}
}

func TestSearchStatusIsCachedAndRefreshes(t *testing.T) {
	calls := 0
	rt, now := statusRuntime(t, teiDefaultModel, func(string, int, time.Duration) (ragEmbedder, error) {
		calls++
		return &ragTestEmbedder{model: teiDefaultModel, dims: 2}, nil
	})
	for i := 0; i < 20; i++ {
		rt.searchStatus()
	}
	if calls != 1 {
		t.Fatalf("20 polls inside the cache window probed the service %d times, want 1", calls)
	}
	*now = now.Add(searchStatusCacheFor + time.Second)
	rt.searchStatus()
	if calls != 2 {
		t.Fatalf("after the cache window the service was probed %d times in total, want 2", calls)
	}
}

func TestSearchStatusProbeIsShort(t *testing.T) {
	var got time.Duration
	rt, _ := statusRuntime(t, teiDefaultModel, func(_ string, _ int, d time.Duration) (ragEmbedder, error) {
		got = d
		return &ragTestEmbedder{model: teiDefaultModel, dims: 2}, nil
	})
	rt.searchStatus()
	if got != searchStatusProbeTimeout || got > 2*time.Second {
		t.Fatalf("probe timeout %s", got)
	}
}
