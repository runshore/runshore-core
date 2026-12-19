package ai

// chat_history.go -- saved Ask AI conversations (2026-10-08).
//
// One JSON file per chat in AI_CHAT_DIR (default ~/.dbplat/ai-chats):
// outside the repository, so chats are never committed. Directory 0700,
// files 0600. Disk use is bounded: at most 1 MB per chat, and after every
// save the oldest chats are deleted until there are at most AI_CHAT_MAX_CHATS
// chats (default 50) using at most AI_CHAT_MAX_MB (default 10 MB). The chat
// just saved is never the one deleted. The assistant's own tools cannot read
// these routes (engineProvider refuses every /api/v1/ai path).

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
)

const (
	maxSavedChatBytes      = 1 << 20 // per chat
	maxSavedChatMessages   = 400
	defaultMaxSavedChats   = 50
	defaultMaxSavedChatsMB = 10
	chatTitleChars         = 70
)

var chatIDPattern = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{7,63}$`)

// SavedChat is one stored conversation. Messages are kept exactly as the UI
// sent them (role, content, sources, web links).
type SavedChat struct {
	ID       string            `json:"id"`
	Title    string            `json:"title"`
	Scope    string            `json:"scope,omitempty"`
	Created  time.Time         `json:"created"`
	Updated  time.Time         `json:"updated"`
	Messages []json.RawMessage `json:"messages"`
}

// SavedChatSummary is one row of the saved-chats list.
type SavedChatSummary struct {
	ID       string    `json:"id"`
	Title    string    `json:"title"`
	Scope    string    `json:"scope,omitempty"`
	Updated  time.Time `json:"updated"`
	Messages int       `json:"messages"`
	Bytes    int64     `json:"bytes"`
}

type chatStore struct {
	dir      string
	maxChats int
	maxBytes int64
	now      func() time.Time
	mu       sync.Mutex
}

// chatHistoryDir is AI_CHAT_DIR, else ~/.dbplat/ai-chats ("" if no home).
func chatHistoryDir() string {
	if d := strings.TrimSpace(os.Getenv("AI_CHAT_DIR")); d != "" {
		return d
	}
	home, err := os.UserHomeDir()
	if err != nil || home == "" {
		return ""
	}
	return filepath.Join(home, ".dbplat", "ai-chats")
}

func envPositiveInt(name string, def int) int {
	if n, err := strconv.Atoi(strings.TrimSpace(os.Getenv(name))); err == nil && n > 0 {
		return n
	}
	return def
}

func newChatStore(dir string) *chatStore {
	return &chatStore{
		dir:      dir,
		maxChats: envPositiveInt("AI_CHAT_MAX_CHATS", defaultMaxSavedChats),
		maxBytes: int64(envPositiveInt("AI_CHAT_MAX_MB", defaultMaxSavedChatsMB)) << 20,
		now:      time.Now,
	}
}

var (
	errChatNotFound = errors.New("chat not found")
	errChatTooLarge = fmt.Errorf("chat is too large to save (limit %d MB per chat) -- start a new chat", maxSavedChatBytes>>20)
)

func (s *chatStore) path(id string) string { return filepath.Join(s.dir, id+".json") }

func (s *chatStore) ensureDir() error {
	if s.dir == "" {
		return errors.New("no home directory for saved chats (set AI_CHAT_DIR)")
	}
	if err := os.MkdirAll(s.dir, 0o700); err != nil {
		return err
	}
	return os.Chmod(s.dir, 0o700)
}

func (s *chatStore) read(id string) (*SavedChat, error) {
	data, err := os.ReadFile(s.path(id))
	if errors.Is(err, os.ErrNotExist) {
		return nil, errChatNotFound
	}
	if err != nil {
		return nil, err
	}
	var chat SavedChat
	if err := json.Unmarshal(data, &chat); err != nil {
		return nil, fmt.Errorf("saved chat is unreadable: %w", err)
	}
	return &chat, nil
}

// list returns all chats, newest first. Unreadable files are skipped.
func (s *chatStore) list() ([]SavedChatSummary, error) {
	entries, err := os.ReadDir(s.dir)
	if errors.Is(err, os.ErrNotExist) {
		return []SavedChatSummary{}, nil
	}
	if err != nil {
		return nil, err
	}
	out := []SavedChatSummary{}
	for _, e := range entries {
		id := strings.TrimSuffix(e.Name(), ".json")
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") || !chatIDPattern.MatchString(id) {
			continue
		}
		chat, err := s.read(id)
		if err != nil {
			continue
		}
		var size int64
		if info, err := e.Info(); err == nil {
			size = info.Size()
		}
		out = append(out, SavedChatSummary{ID: id, Title: chat.Title, Scope: chat.Scope,
			Updated: chat.Updated, Messages: len(chat.Messages), Bytes: size})
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Updated.After(out[j].Updated) })
	return out, nil
}

// save writes the chat atomically, then prunes the oldest other chats so the
// store stays within its count and size limits. It returns how many were
// pruned.
func (s *chatStore) save(id, title, scope string, messages []json.RawMessage) (*SavedChat, int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.ensureDir(); err != nil {
		return nil, 0, err
	}
	now := s.now().UTC()
	chat := &SavedChat{ID: id, Title: title, Scope: scope, Created: now, Updated: now, Messages: messages}
	if old, err := s.read(id); err == nil {
		chat.Created = old.Created
		if chat.Title == "" {
			chat.Title = old.Title
		}
	}
	if chat.Title == "" {
		chat.Title = chatTitle(messages)
	}
	data, err := json.Marshal(chat)
	if err != nil {
		return nil, 0, err
	}
	if len(data) > maxSavedChatBytes {
		return nil, 0, errChatTooLarge
	}
	tmp, err := os.CreateTemp(s.dir, ".chat-*.tmp")
	if err != nil {
		return nil, 0, err
	}
	defer os.Remove(tmp.Name())
	if err := tmp.Chmod(0o600); err != nil {
		tmp.Close()
		return nil, 0, err
	}
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		return nil, 0, err
	}
	if err := tmp.Close(); err != nil {
		return nil, 0, err
	}
	if err := os.Rename(tmp.Name(), s.path(id)); err != nil {
		return nil, 0, err
	}
	return chat, s.prune(id), nil
}

// prune deletes the oldest chats (never keep) while over either limit.
func (s *chatStore) prune(keep string) int {
	chats, err := s.list()
	if err != nil {
		return 0
	}
	var total int64
	for _, c := range chats {
		total += c.Bytes
	}
	removed := 0
	for i := len(chats) - 1; i >= 0 && (len(chats)-removed > s.maxChats || total > s.maxBytes); i-- {
		if chats[i].ID == keep {
			continue
		}
		if os.Remove(s.path(chats[i].ID)) == nil {
			total -= chats[i].Bytes
			removed++
		}
	}
	return removed
}

func (s *chatStore) remove(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	err := os.Remove(s.path(id))
	if errors.Is(err, os.ErrNotExist) {
		return errChatNotFound
	}
	return err
}

// chatTitle is the first user message, on one line, shortened.
func chatTitle(messages []json.RawMessage) string {
	for _, raw := range messages {
		var m struct {
			Role    string `json:"role"`
			Content string `json:"content"`
		}
		if json.Unmarshal(raw, &m) == nil && m.Role == "user" {
			t := strings.Join(strings.Fields(m.Content), " ")
			if r := []rune(t); len(r) > chatTitleChars {
				t = string(r[:chatTitleChars-3]) + "..."
			}
			return t
		}
	}
	return "Untitled chat"
}

// validChatMessages checks every message is {role: user|assistant, content: string}.
func validChatMessages(messages []json.RawMessage) error {
	if len(messages) == 0 {
		return errors.New("nothing to save: the chat has no messages")
	}
	if len(messages) > maxSavedChatMessages {
		return fmt.Errorf("chat has more than %d messages -- start a new chat", maxSavedChatMessages)
	}
	for i, raw := range messages {
		var m struct {
			Role    string           `json:"role"`
			Content *json.RawMessage `json:"content"`
		}
		if err := json.Unmarshal(raw, &m); err != nil {
			return fmt.Errorf("message %d is not an object", i+1)
		}
		var text string
		if m.Content == nil || json.Unmarshal(*m.Content, &text) != nil {
			return fmt.Errorf("message %d has no text content", i+1)
		}
		if m.Role != "user" && m.Role != "assistant" {
			return fmt.Errorf("message %d has an invalid role", i+1)
		}
	}
	return nil
}

// registerChatHistoryRoutes wires the saved-chat endpoints:
//
//	GET    /api/v1/ai/chats      list (newest first) plus disk use and limits
//	GET    /api/v1/ai/chats/:id  one chat
//	PUT    /api/v1/ai/chats/:id  create or replace a chat
//	DELETE /api/v1/ai/chats/:id  delete a chat
func registerChatHistoryRoutes(r *gin.Engine, s *chatStore) {
	validID := func(c *gin.Context) (string, bool) {
		id := c.Param("id")
		if !chatIDPattern.MatchString(id) {
			c.JSON(http.StatusBadRequest, gin.H{"error": "invalid chat id"})
			return "", false
		}
		return id, true
	}
	unavailable := func(c *gin.Context, err error) {
		c.JSON(http.StatusServiceUnavailable, gin.H{"error": "saved chats unavailable: " + err.Error()})
	}

	r.GET("/api/v1/ai/chats", func(c *gin.Context) {
		if s.dir == "" {
			unavailable(c, errors.New("no home directory (set AI_CHAT_DIR)"))
			return
		}
		chats, err := s.list()
		if err != nil {
			unavailable(c, err)
			return
		}
		var used int64
		for _, ch := range chats {
			used += ch.Bytes
		}
		c.JSON(http.StatusOK, gin.H{"chats": chats, "bytes_used": used,
			"max_bytes": s.maxBytes, "max_chats": s.maxChats})
	})

	r.GET("/api/v1/ai/chats/:id", func(c *gin.Context) {
		id, ok := validID(c)
		if !ok {
			return
		}
		chat, err := s.read(id)
		if errors.Is(err, errChatNotFound) {
			c.JSON(http.StatusNotFound, gin.H{"error": err.Error()})
			return
		}
		if err != nil {
			unavailable(c, err)
			return
		}
		c.JSON(http.StatusOK, chat)
	})

	r.PUT("/api/v1/ai/chats/:id", func(c *gin.Context) {
		id, ok := validID(c)
		if !ok {
			return
		}
		body, err := io.ReadAll(io.LimitReader(c.Request.Body, maxSavedChatBytes+1))
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": "invalid request body"})
			return
		}
		if len(body) > maxSavedChatBytes {
			c.JSON(http.StatusRequestEntityTooLarge, gin.H{"error": errChatTooLarge.Error()})
			return
		}
		var req struct {
			Title    string            `json:"title"`
			Scope    string            `json:"scope"`
			Messages []json.RawMessage `json:"messages"`
		}
		if err := json.Unmarshal(body, &req); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": "invalid request body"})
			return
		}
		if err := validChatMessages(req.Messages); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
			return
		}
		scope := strings.ToLower(strings.TrimSpace(req.Scope))
		if scope != "" && !containsString(validScopes, scope) {
			scope = ""
		}
		title := strings.Join(strings.Fields(req.Title), " ")
		if r := []rune(title); len(r) > chatTitleChars {
			title = string(r[:chatTitleChars])
		}
		chat, pruned, err := s.save(id, title, scope, req.Messages)
		if errors.Is(err, errChatTooLarge) {
			c.JSON(http.StatusRequestEntityTooLarge, gin.H{"error": err.Error()})
			return
		}
		if err != nil {
			unavailable(c, err)
			return
		}
		c.JSON(http.StatusOK, gin.H{"id": chat.ID, "title": chat.Title, "updated": chat.Updated, "pruned": pruned})
	})

	r.DELETE("/api/v1/ai/chats/:id", func(c *gin.Context) {
		id, ok := validID(c)
		if !ok {
			return
		}
		if err := s.remove(id); err != nil && !errors.Is(err, errChatNotFound) {
			unavailable(c, err)
			return
		}
		c.JSON(http.StatusOK, gin.H{"deleted": id})
	})
}
