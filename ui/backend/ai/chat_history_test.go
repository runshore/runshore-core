package ai

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
)

func chTestServer(t *testing.T, maxChats int, maxBytes int64) (*gin.Engine, *chatStore) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	s := newChatStore(filepath.Join(t.TempDir(), "ai-chats"))
	s.maxChats, s.maxBytes = maxChats, maxBytes
	clock := time.Date(2026, 10, 8, 12, 0, 0, 0, time.UTC)
	s.now = func() time.Time { clock = clock.Add(time.Minute); return clock }
	r := gin.New()
	registerChatHistoryRoutes(r, s)
	return r, s
}

func chDo(r *gin.Engine, method, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

const chBody = `{"scope":"aws","messages":[{"role":"user","content":"Is my  MySQL\ncluster healthy?"},` +
	`{"role":"assistant","content":"Yes.","toolCalls":[{"tool":"get_database_health"}],"citations":[{"url":"https://docs.percona.com/x","title":"PXC"}]}]}`

func TestChatHistorySaveListOpenDelete(t *testing.T) {
	r, s := chTestServer(t, 50, 10<<20)
	if w := chDo(r, "PUT", "/api/v1/ai/chats/chat-0001", chBody); w.Code != 200 {
		t.Fatalf("save: %d %s", w.Code, w.Body)
	}
	w := chDo(r, "GET", "/api/v1/ai/chats/chat-0001", "")
	var chat SavedChat
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &chat) != nil {
		t.Fatalf("open: %d %s", w.Code, w.Body)
	}
	if chat.Title != "Is my MySQL cluster healthy?" || chat.Scope != "aws" || len(chat.Messages) != 2 {
		t.Fatalf("unexpected chat: %+v", chat)
	}
	if !strings.Contains(string(chat.Messages[1]), "docs.percona.com") || !strings.Contains(string(chat.Messages[1]), "get_database_health") {
		t.Fatal("sources and web links must be kept with the answer")
	}
	created := chat.Created
	chDo(r, "PUT", "/api/v1/ai/chats/chat-0001", chBody)
	chat2, _ := s.read("chat-0001")
	if !chat2.Created.Equal(created) || !chat2.Updated.After(created) {
		t.Fatal("re-saving must keep Created and move Updated")
	}
	chDo(r, "PUT", "/api/v1/ai/chats/chat-0002", strings.Replace(chBody, "Is my", "Second", 1))
	w = chDo(r, "GET", "/api/v1/ai/chats", "")
	var list struct {
		Chats     []SavedChatSummary `json:"chats"`
		BytesUsed int64              `json:"bytes_used"`
	}
	if json.Unmarshal(w.Body.Bytes(), &list) != nil || len(list.Chats) != 2 || list.Chats[0].ID != "chat-0002" || list.BytesUsed <= 0 {
		t.Fatalf("list must be newest first with disk use: %s", w.Body)
	}
	if w := chDo(r, "DELETE", "/api/v1/ai/chats/chat-0001", ""); w.Code != 200 {
		t.Fatalf("delete: %d", w.Code)
	}
	if w := chDo(r, "GET", "/api/v1/ai/chats/chat-0001", ""); w.Code != 404 {
		t.Fatalf("deleted chat must be gone, got %d", w.Code)
	}
}

func TestChatHistoryFilesArePrivate(t *testing.T) {
	r, s := chTestServer(t, 50, 10<<20)
	chDo(r, "PUT", "/api/v1/ai/chats/chat-0001", chBody)
	for path, want := range map[string]os.FileMode{s.dir: 0o700, s.path("chat-0001"): 0o600} {
		info, err := os.Stat(path)
		if err != nil || info.Mode().Perm() != want {
			t.Fatalf("%s mode = %v, want %v", path, info.Mode().Perm(), want)
		}
	}
	left, _ := filepath.Glob(filepath.Join(s.dir, ".chat-*"))
	if len(left) != 0 {
		t.Fatalf("temporary files left behind: %v", left)
	}
}

func TestChatHistoryRejectsBadInput(t *testing.T) {
	r, s := chTestServer(t, 50, 10<<20)
	cases := map[string]struct {
		path, body string
		want       int
	}{
		"path traversal":  {"/api/v1/ai/chats/..%2F..%2Fetc", chBody, 404},
		"dot-dot id":      {"/api/v1/ai/chats/..", chBody, 400},
		"upper-case id":   {"/api/v1/ai/chats/CHAT-0001", chBody, 400},
		"short id":        {"/api/v1/ai/chats/abc", chBody, 400},
		"no messages":     {"/api/v1/ai/chats/chat-0001", `{"messages":[]}`, 400},
		"bad role":        {"/api/v1/ai/chats/chat-0001", `{"messages":[{"role":"system","content":"x"}]}`, 400},
		"non-text":        {"/api/v1/ai/chats/chat-0001", `{"messages":[{"role":"user","content":{"a":1}}]}`, 400},
		"not json":        {"/api/v1/ai/chats/chat-0001", `nope`, 400},
		"over 1 MB":       {"/api/v1/ai/chats/chat-0001", `{"messages":[{"role":"user","content":"` + strings.Repeat("x", maxSavedChatBytes) + `"}]}`, 413},
		"too many in one": {"/api/v1/ai/chats/chat-0001", `{"messages":[` + strings.TrimSuffix(strings.Repeat(`{"role":"user","content":"x"},`, maxSavedChatMessages+1), ",") + `]}`, 400},
	}
	for name, tc := range cases {
		if w := chDo(r, "PUT", tc.path, tc.body); w.Code != tc.want {
			t.Errorf("%s: got %d want %d (%s)", name, w.Code, tc.want, w.Body)
		}
	}
	if chats, _ := s.list(); len(chats) != 0 {
		t.Fatalf("rejected requests must save nothing, found %d", len(chats))
	}
	if w := chDo(r, "PUT", "/api/v1/ai/chats/chat-0001", strings.Replace(chBody, `"aws"`, `"mars"`, 1)); w.Code != 200 {
		t.Fatalf("unknown scope is dropped, not fatal: %d", w.Code)
	}
	if c, _ := s.read("chat-0001"); c.Scope != "" {
		t.Fatalf("unknown scope stored: %q", c.Scope)
	}
}

func TestChatHistoryDiskLimitsDeleteOldestFirst(t *testing.T) {
	r, s := chTestServer(t, 3, 10<<20)
	for i := 1; i <= 5; i++ {
		chDo(r, "PUT", fmt.Sprintf("/api/v1/ai/chats/chat-%04d", i), chBody)
	}
	chats, _ := s.list()
	if len(chats) != 3 || chats[0].ID != "chat-0005" || chats[2].ID != "chat-0003" {
		t.Fatalf("count limit: want newest 3 kept, got %+v", chats)
	}

	// Size limit: each chat is ~300 KB; a 1 MB budget keeps 3.
	r, s = chTestServer(t, 50, 1<<20)
	big := `{"messages":[{"role":"user","content":"` + strings.Repeat("y", 300<<10) + `"}]}`
	for i := 1; i <= 6; i++ {
		if w := chDo(r, "PUT", fmt.Sprintf("/api/v1/ai/chats/chat-%04d", i), big); w.Code != 200 {
			t.Fatalf("save %d: %d", i, w.Code)
		}
	}
	chats, _ = s.list()
	var used int64
	for _, c := range chats {
		used += c.Bytes
	}
	if used > 1<<20 || len(chats) != 3 || chats[0].ID != "chat-0006" {
		t.Fatalf("size limit: %d chats, %d bytes", len(chats), used)
	}

	// The chat being saved is never deleted, even if it alone is over budget.
	r, s = chTestServer(t, 50, 100<<10)
	chDo(r, "PUT", "/api/v1/ai/chats/chat-0001", chBody)
	chDo(r, "PUT", "/api/v1/ai/chats/chat-0002", big)
	if _, err := s.read("chat-0002"); err != nil {
		t.Fatal("the chat just saved must be kept")
	}
	if _, err := s.read("chat-0001"); err == nil {
		t.Fatal("older chat should have been deleted to make room")
	}
}

func TestChatHistoryLimitsFromEnvironment(t *testing.T) {
	t.Setenv("AI_CHAT_MAX_CHATS", "7")
	t.Setenv("AI_CHAT_MAX_MB", "2")
	s := newChatStore(t.TempDir())
	if s.maxChats != 7 || s.maxBytes != 2<<20 {
		t.Fatalf("got %d chats / %d bytes", s.maxChats, s.maxBytes)
	}
	t.Setenv("AI_CHAT_MAX_CHATS", "-1")
	t.Setenv("AI_CHAT_MAX_MB", "lots")
	s = newChatStore(t.TempDir())
	if s.maxChats != defaultMaxSavedChats || s.maxBytes != defaultMaxSavedChatsMB<<20 {
		t.Fatal("bad values must fall back to the defaults")
	}
	t.Setenv("AI_CHAT_DIR", "/tmp/somewhere")
	if chatHistoryDir() != "/tmp/somewhere" {
		t.Fatal("AI_CHAT_DIR not honoured")
	}
}

func TestChatHistoryNotReadableByAssistantTools(t *testing.T) {
	r, _ := chTestServer(t, 50, 10<<20)
	p := &engineProvider{engine: r}
	if _, _, err := p.Get(context.Background(), "/api/v1/ai/chats", nil); err == nil {
		t.Fatal("the assistant's tools must not be able to read saved chats")
	}
}

func TestChatHistoryUnavailableWithoutDirectory(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	registerChatHistoryRoutes(r, &chatStore{maxChats: 1, maxBytes: 1, now: time.Now})
	if w := chDo(r, "GET", "/api/v1/ai/chats", ""); w.Code != http.StatusServiceUnavailable {
		t.Fatalf("got %d", w.Code)
	}
	if w := chDo(r, "PUT", "/api/v1/ai/chats/chat-0001", chBody); w.Code != http.StatusServiceUnavailable {
		t.Fatalf("got %d", w.Code)
	}
}
