package ai

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestAnnotateRetrievalTraceHybrid(t *testing.T) {
	trace := ToolTrace{Tool: "search_runbooks"}
	res := &toolResult{Data: map[string]any{"retrieval_mode": "hybrid", "retrieval_status": "hybrid"}}
	annotateRetrievalTrace(&trace, res)
	if trace.RetrievalMode != "hybrid" || trace.RetrievalStatus != "hybrid" || trace.RetrievalFallbackReason != "" {
		t.Fatalf("unexpected trace: %+v", trace)
	}
}

func TestAnnotateRetrievalTraceFallback(t *testing.T) {
	trace := ToolTrace{Tool: "search_runbooks"}
	res := &toolResult{Data: map[string]any{
		"retrieval_mode": "hybrid", "retrieval_status": "lexical_fallback",
		"retrieval_fallback_reason": "TEI unavailable",
	}}
	annotateRetrievalTrace(&trace, res)
	if trace.RetrievalStatus != "lexical_fallback" || trace.RetrievalFallbackReason != "TEI unavailable" {
		t.Fatalf("unexpected trace: %+v", trace)
	}
	out, _ := json.Marshal(trace)
	for _, want := range []string{`"retrieval_status":"lexical_fallback"`, `"retrieval_fallback_reason":"TEI unavailable"`} {
		if !strings.Contains(string(out), want) {
			t.Fatalf("JSON %s missing %s", out, want)
		}
	}
}

func TestAnnotateRetrievalTraceIgnoresOtherTools(t *testing.T) {
	trace := ToolTrace{Tool: "list_evidence"}
	annotateRetrievalTrace(&trace, &toolResult{Data: map[string]any{"retrieval_status": "hybrid"}})
	out, _ := json.Marshal(trace)
	if trace.RetrievalStatus != "" || strings.Contains(string(out), "retrieval_") {
		t.Fatalf("non-retrieval tool was annotated: %s", out)
	}
}

func TestAnnotateRetrievalTraceNilSafe(t *testing.T) {
	annotateRetrievalTrace(nil, nil)
	trace := ToolTrace{Tool: "search_runbooks"}
	annotateRetrievalTrace(&trace, &toolResult{})
	annotateRetrievalTrace(&trace, nil)
	if trace.RetrievalStatus != "" {
		t.Fatalf("unexpected annotation: %+v", trace)
	}
}
