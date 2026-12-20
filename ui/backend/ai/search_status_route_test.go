package ai

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
)

// RunShore 2 r5 phase 8c: the route exists, is GET-only and returns only the fixed fields.
func TestSearchStatusRoute(t *testing.T) {
	gin.SetMode(gin.TestMode)
	breakerIndex(t, teiDefaultModel)
	t.Setenv("AI_CHAT_DIR", t.TempDir())
	t.Setenv("RAG_RETRIEVAL_MODE", "")
	t.Setenv("RAG_QUERY_EMBED_URL", "http://127.0.0.1:1") // nothing listens: TEI is "off"
	r := gin.New()
	RegisterRoutes(r)

	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/api/v1/ai/search-status", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("status %d: %s", w.Code, w.Body.String())
	}
	var got map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if len(got) != 5 || got["search"] != "keyword" || got["reason"] != "tei_off" || got["service"] != "off" {
		t.Fatalf("unexpected body: %s", w.Body.String())
	}
	if strings.Contains(w.Body.String(), "127.0.0.1") {
		t.Fatalf("body leaks the address: %s", w.Body.String())
	}

	for _, method := range []string{http.MethodPost, http.MethodPut, http.MethodDelete} {
		w = httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(method, "/api/v1/ai/search-status", nil))
		if w.Code == http.StatusOK {
			t.Fatalf("%s must not be accepted", method)
		}
	}
}
