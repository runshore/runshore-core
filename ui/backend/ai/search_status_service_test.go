package ai

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestProbeEmbeddingServiceAnswersOnOrOff(t *testing.T) {
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/info" {
			_, _ = w.Write([]byte(`{"model_id":"BAAI/bge-small-en-v1.5"}`))
			return
		}
		http.NotFound(w, r)
	}))
	defer up.Close()
	if got := probeEmbeddingService(up.URL, time.Second); got != "on" {
		t.Fatalf("a service that answers /info must be on, got %q", got)
	}
	if got := probeEmbeddingService(up.URL+"/", time.Second); got != "on" {
		t.Fatalf("a trailing slash must not matter, got %q", got)
	}

	broken := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { http.Error(w, "loading", http.StatusServiceUnavailable) }))
	defer broken.Close()
	if got := probeEmbeddingService(broken.URL, time.Second); got != "off" {
		t.Fatalf("a service that answers an error must be off, got %q", got)
	}

	down := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {}))
	url := down.URL
	down.Close()
	if got := probeEmbeddingService(url, time.Second); got != "off" {
		t.Fatalf("nothing listening must be off, got %q", got)
	}
}

func TestProbeEmbeddingServiceGivesUpQuickly(t *testing.T) {
	slow := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { time.Sleep(600 * time.Millisecond) }))
	defer slow.Close()
	start := time.Now()
	if got := probeEmbeddingService(slow.URL, 100*time.Millisecond); got != "off" {
		t.Fatalf("a service that does not answer in time must be off, got %q", got)
	}
	if time.Since(start) > 400*time.Millisecond {
		t.Fatalf("the probe waited too long: %v", time.Since(start))
	}
}

// The status says on or off and nothing else: no address, port or path leaks into the answer.
func TestSearchStatusServiceFieldIsOnlyOnOrOff(t *testing.T) {
	rt, _ := statusRuntime(t, teiDefaultModel, okEmbedder(teiDefaultModel))
	rt.probeService = func() string { return serviceOn }
	if s := rt.searchStatus(); s.Service != "on" {
		t.Fatalf("service %q, want on", s.Service)
	}
	rt2, _ := statusRuntime(t, teiDefaultModel, okEmbedder(teiDefaultModel))
	rt2.probeService = func() string { return serviceOff }
	s := rt2.searchStatus()
	if s.Service != "off" {
		t.Fatalf("service %q, want off", s.Service)
	}
	for _, v := range []string{s.Message, s.Reason, s.Service, s.Docs} {
		if strings.Contains(v, "127.0.0.1") || strings.Contains(v, ":18080") {
			t.Fatalf("an address leaked into the status: %q", v)
		}
	}
}

// With no index the service state is still reported (the reason stays no_index).
func TestSearchStatusReportsServiceEvenWithoutAnIndex(t *testing.T) {
	rt, _ := statusRuntime(t, teiDefaultModel, okEmbedder(teiDefaultModel))
	t.Setenv("RAG_INDEX_PATH", t.TempDir()+"/missing.json")
	rt.probeService = func() string { return serviceOn }
	s := rt.searchStatus()
	if s.Reason != "no_index" || s.Service != "on" {
		t.Fatalf("got reason %q service %q, want no_index and on", s.Reason, s.Service)
	}
}
