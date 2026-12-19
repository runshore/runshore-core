package ai

import (
	"fmt"
	"log"
)

// annotateRetrievalTrace copies the retrieval metadata that searchRunbooks
// already records in its tool result into the API/UI tool trace, so callers of
// /api/v1/ai/chat can see whether hybrid, vector, lexical or lexical_fallback
// retrieval was used, and why a fallback happened. It changes no retrieval
// behaviour and adds no endpoint. It logs one line per search (no query text).
func annotateRetrievalTrace(trace *ToolTrace, res *toolResult) {
	if trace == nil || res == nil || trace.Tool != "search_runbooks" {
		return
	}
	data, ok := res.Data.(map[string]any)
	if !ok {
		return
	}
	trace.RetrievalMode = ragTraceString(data, "retrieval_mode")
	trace.RetrievalStatus = ragTraceString(data, "retrieval_status")
	trace.RetrievalFallbackReason = ragTraceString(data, "retrieval_fallback_reason")
	log.Printf("ai: search_runbooks retrieval_mode=%s retrieval_status=%s fallback_reason=%q",
		trace.RetrievalMode, trace.RetrievalStatus, trace.RetrievalFallbackReason)
}

func ragTraceString(data map[string]any, key string) string {
	v, ok := data[key]
	if !ok || v == nil {
		return ""
	}
	if s, ok := v.(string); ok {
		return s
	}
	return fmt.Sprint(v)
}
