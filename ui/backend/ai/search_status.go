package ai

// search_status.go tells the Ask AI tab which kind of search is in use right now
// (RunShore 2, r5 phase 8c). It only READS: it checks the retrieval setting, the
// index file and whether the embedding service (TEI) answers. It never starts or
// stops anything, and it is not offered to the model as a tool.

import (
	"time"
)

const (
	searchStatusProbeTimeout = 1 * time.Second
	searchStatusCacheFor     = 5 * time.Second
	searchStatusDocs         = "docs/ask-ai-search.md"
)

// searchStatus is the whole response. Reasons are fixed codes; error text, URLs
// and file paths from the machine are never included.
type searchStatus struct {
	Search  string `json:"search"`  // "keyword" or "meaning" (meaning = vector or hybrid, plus keywords)
	Reason  string `json:"reason"`  // ok | configured_keyword | no_index | tei_off | paused | model_mismatch
	Message string `json:"message"` // plain English for the tab
	Docs    string `json:"docs"`    // customer page that explains TEI and how to turn it on or off
	Service string `json:"service"` // "on" or "off": does the embedding service itself answer (independent of the index)
}

var searchStatusMessages = map[string]string{
	"ok":                 "Search: keywords + meaning (the embedding service is on).",
	"configured_keyword": "Search: keywords only (set by RAG_RETRIEVAL_MODE).",
	"no_index":           "Search: keywords only (this install has no meaning index).",
	"tei_off":            "Search: keywords only (the embedding service is off). Turn it on for meaning search.",
	"paused":             "Search: keywords only for a moment (the embedding service stopped answering; it is retried automatically).",
	"model_mismatch":     "Search: keywords only (the embedding service does not match the index; see the guide).",
}

func newSearchStatus(reason string) searchStatus {
	s := searchStatus{Search: "keyword", Reason: reason, Message: searchStatusMessages[reason], Docs: searchStatusDocs}
	if reason == "ok" {
		s.Search = "meaning"
	}
	return s
}

// searchStatus is cached for a few seconds so a busy tab cannot hammer the service.
func (r *ragRuntime) searchStatus() searchStatus {
	r.mu.Lock()
	if r.statusUntil.After(r.now()) {
		s := r.statusCached
		r.mu.Unlock()
		return s
	}
	r.mu.Unlock()
	s := r.computeSearchStatus()
	r.mu.Lock()
	r.statusCached, r.statusUntil = s, r.now().Add(searchStatusCacheFor)
	r.mu.Unlock()
	return s
}

// computeSearchStatus adds the service state to the reason. The service is probed even when
// there is no index, so the AI Search button can always show On or Off.
func (r *ragRuntime) computeSearchStatus() searchStatus {
	s := r.computeSearchReason()
	if r.probeService != nil {
		s.Service = r.probeService()
	} else {
		s.Service = probeEmbeddingService(queryEmbedURL(), searchStatusProbeTimeout)
	}
	return s
}

func (r *ragRuntime) computeSearchReason() searchStatus {
	mode, err := configuredRAGRetrievalMode()
	if err == nil && mode == "lexical" {
		return newSearchStatus("configured_keyword")
	}
	idx, err := r.loadIndex()
	if err != nil {
		return newSearchStatus("no_index")
	}
	if r.breakerCheck() != nil {
		return newSearchStatus("paused")
	}
	factory := r.newEmbedder
	if factory == nil {
		return newSearchStatus("tei_off")
	}
	emb, err := factory(queryEmbedURL(), idx.Dims, searchStatusProbeTimeout)
	if err != nil {
		return newSearchStatus("tei_off")
	}
	if emb.Model() != idx.Model || emb.Dims() != idx.Dims {
		return newSearchStatus("model_mismatch")
	}
	return newSearchStatus("ok")
}
