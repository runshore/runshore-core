package ai

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
)

// Unit tests with test doubles. They never call the real Anthropic API and do
// not prove live behaviour against a running platform.

type providerCall struct {
	path  string
	query url.Values
}

type fakeProvider struct {
	mu      sync.Mutex
	calls   []providerCall
	respond func(path string, query url.Values) (int, []byte, error)
}

func (f *fakeProvider) Get(_ context.Context, path string, query url.Values) (int, []byte, error) {
	f.mu.Lock()
	f.calls = append(f.calls, providerCall{path: path, query: query})
	f.mu.Unlock()
	if f.respond == nil {
		return http.StatusOK, []byte(`{"ok":true}`), nil
	}
	return f.respond(path, query)
}

type fakeAnthropic struct {
	mu       sync.Mutex
	requests []MessagesRequest
	script   []MessagesResponse
	server   *httptest.Server
}

func newFakeAnthropic(t *testing.T, script ...MessagesResponse) *fakeAnthropic {
	t.Helper()
	f := &fakeAnthropic{script: script}
	f.server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/messages" {
			http.NotFound(w, r)
			return
		}
		if r.Header.Get("x-api-key") == "" || r.Header.Get("anthropic-version") == "" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		var req MessagesRequest
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		f.mu.Lock()
		idx := len(f.requests)
		f.requests = append(f.requests, req)
		f.mu.Unlock()

		resp := f.script[len(f.script)-1]
		if idx < len(f.script) {
			resp = f.script[idx]
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(resp)
	}))
	t.Cleanup(f.server.Close)
	return f
}

func (f *fakeAnthropic) client() *Client {
	return &Client{apiKey: "test-key", model: "test-model", baseURL: f.server.URL, maxTokens: 256, http: f.server.Client()}
}

func textResponse(text string) MessagesResponse {
	return MessagesResponse{Type: "message", Role: "assistant", StopReason: "end_turn",
		Content: []ContentBlock{{Type: "text", Text: text}}}
}

func toolUseResponse(uses ...ContentBlock) MessagesResponse {
	return MessagesResponse{Type: "message", Role: "assistant", StopReason: "tool_use", Content: uses}
}

func toolUse(id, name, input string) ContentBlock {
	return ContentBlock{Type: "tool_use", ID: id, Name: name, Input: json.RawMessage(input)}
}

func newTestAgent(c *Client, p StateProvider, maxIterations int) *Agent {
	return &Agent{
		newClient: func() (*Client, error) { return c, nil },
		dispatcher: &dispatcher{
			provider: p,
			timeout:  time.Second,
			now:      func() time.Time { return time.Date(2026, 10, 1, 12, 0, 0, 0, time.UTC) },
		},
		maxIterations: maxIterations,
	}
}

func postChat(t *testing.T, a *Agent, body string) *httptest.ResponseRecorder {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.POST("/api/v1/ai/chat", a.handleChat)
	req := httptest.NewRequest(http.MethodPost, "/api/v1/ai/chat", strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	return rec
}

func decodeChat(t *testing.T, rec *httptest.ResponseRecorder) ChatResponse {
	t.Helper()
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, body = %s", rec.Code, rec.Body.String())
	}
	var resp ChatResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode chat response: %v", err)
	}
	return resp
}

func lastToolResults(t *testing.T, req MessagesRequest) []ContentBlock {
	t.Helper()
	last := req.Messages[len(req.Messages)-1]
	if last.Role != "user" {
		t.Fatalf("last message role = %q, want user", last.Role)
	}
	for _, b := range last.Content {
		if b.Type != "tool_result" {
			t.Fatalf("last message contains non-tool_result block %q", b.Type)
		}
	}
	return last.Content
}

// 1. Missing ANTHROPIC_API_KEY.
func TestMissingAPIKey(t *testing.T) {
	t.Setenv("ANTHROPIC_API_KEY", "")
	t.Setenv("ANTHROPIC_MODEL", "some-model")
	a := &Agent{
		newClient:     NewClientFromEnv,
		dispatcher:    &dispatcher{provider: &fakeProvider{}, timeout: time.Second, now: time.Now},
		maxIterations: 3,
	}
	rec := postChat(t, a, `{"message":"hello"}`)
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("status = %d, want 503", rec.Code)
	}
	if !strings.Contains(rec.Body.String(), "ANTHROPIC_API_KEY") {
		t.Fatalf("body does not name the missing key: %s", rec.Body.String())
	}
	if strings.Contains(rec.Body.String(), `"reply"`) {
		t.Fatalf("a reply was fabricated without an API key: %s", rec.Body.String())
	}
}

// runshore-default-model-v1: an empty model means claude-sonnet-5-5; ADMIN overrides it.
func TestEmptyModelUsesDefault(t *testing.T) {
	t.Setenv("ANTHROPIC_API_KEY", "k")
	t.Setenv("ANTHROPIC_MODEL", "")
	c, err := NewClientFromEnv()
	if err != nil {
		t.Fatalf("err = %v, want the default model", err)
	}
	if c.Model() != "claude-sonnet-5-5" || DefaultModel != "claude-sonnet-5-5" {
		t.Fatalf("model = %q, want claude-sonnet-5-5", c.Model())
	}
	t.Setenv("ANTHROPIC_MODEL", "claude-opus-5-5")
	c, err = NewClientFromEnv()
	if err != nil || c.Model() != "claude-opus-5-5" {
		t.Fatalf("a model set in ADMIN must override the default (err = %v)", err)
	}
	if errors.Is(err, ErrMissingModel) {
		t.Fatalf("ErrMissingModel must no longer be returned")
	}
}

func TestEmptyFinalResponseGetsOneNudgeAndCutoffNote(t *testing.T) {
	first := MessagesResponse{Type: "message", Role: "assistant", StopReason: "max_tokens", Content: []ContentBlock{{Type: "thinking"}}}
	fa := newFakeAnthropic(t, first, textResponse("The evidence-based answer is available."))
	p := &fakeProvider{}
	resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"Review the evidence","scope":"kubernetes"}`))

	if len(fa.requests) != 2 {
		t.Fatalf("Anthropic calls = %d, want exactly 2 (one retry)", len(fa.requests))
	}
	for i, request := range fa.requests {
		if request.MaxTokens != maxAnswerTokens {
			t.Fatalf("request %d max_tokens = %d, want %d", i+1, request.MaxTokens, maxAnswerTokens)
		}
	}
	last := fa.requests[1].Messages[len(fa.requests[1].Messages)-1]
	if last.Role != "user" || len(last.Content) != 1 || last.Content[0].Text != finalAnswerNudge {
		t.Fatalf("second request did not contain the single final-answer nudge: %+v", last)
	}
	if !strings.Contains(resp.Reply, "The evidence-based answer is available.") || !strings.Contains(resp.Reply, answerCutoffNote) {
		t.Fatalf("reply is missing recovered answer or cutoff note: %q", resp.Reply)
	}
}

func TestEmptyFinalResponseNudgesOnlyOnce(t *testing.T) {
	empty := MessagesResponse{Type: "message", Role: "assistant", StopReason: "end_turn", Content: []ContentBlock{{Type: "thinking"}}}
	fa := newFakeAnthropic(t, empty, empty, textResponse("unexpected third call"))
	p := &fakeProvider{}
	resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 4), `{"message":"Review the evidence"}`))

	if len(fa.requests) != 2 {
		t.Fatalf("Anthropic calls = %d, want exactly 2; nudge must be one-time", len(fa.requests))
	}
	if !strings.Contains(resp.Reply, "after one retry") || strings.Contains(resp.Reply, "unexpected third call") {
		t.Fatalf("unexpected fallback reply: %q", resp.Reply)
	}
}

// 2. Normal response without tool use.
func TestNormalResponseWithoutToolUse(t *testing.T) {
	fa := newFakeAnthropic(t, textResponse("Hello."))
	p := &fakeProvider{}
	resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"hi","scope":"docker"}`))

	if resp.Reply != "Hello." {
		t.Fatalf("reply = %q", resp.Reply)
	}
	if len(p.calls) != 0 {
		t.Fatalf("provider called %d times, want 0", len(p.calls))
	}
	if len(fa.requests) != 1 {
		t.Fatalf("anthropic called %d times, want 1", len(fa.requests))
	}
	if got := len(fa.requests[0].Tools); got != len(toolDefinitions()) {
		t.Fatalf("tools offered = %d, want %d", got, len(toolDefinitions()))
	}
	if !strings.Contains(fa.requests[0].System, `"docker"`) {
		t.Fatalf("system prompt does not carry the UI scope")
	}
}

func TestAskAIInputLimitsAndCompleteMultilineForwarding(t *testing.T) {
	t.Setenv("ANTHROPIC_CONTEXT_TOKENS", "200000")
	for _, size := range []int{8000, 50000, 100000} {
		t.Run(fmt.Sprintf("accepted_%d", size), func(t *testing.T) {
			// Include line breaks in the submitted diagnostic evidence and verify
			// the complete exact string reaches the model request.
			message := strings.Repeat("diagnostic line\n", size/16) + strings.Repeat("x", size-(size/16*16))
			body, err := json.Marshal(ChatRequest{Message: message})
			if err != nil {
				t.Fatal(err)
			}
			fa := newFakeAnthropic(t, textResponse("Reviewed the submitted log."))
			rec := postChat(t, newTestAgent(fa.client(), &fakeProvider{}, 3), string(body))
			if rec.Code != http.StatusOK {
				t.Fatalf("status = %d, body = %s", rec.Code, rec.Body.String())
			}
			if len(fa.requests) != 1 || len(fa.requests[0].Messages) != 1 {
				t.Fatalf("model request missing user content: %+v", fa.requests)
			}
			got := fa.requests[0].Messages[0].Content[0].Text
			if got != message {
				t.Fatalf("model received %d characters, want complete %d-character input", utf16Length(got), size)
			}
			if !strings.Contains(got, "\n") {
				t.Fatal("multiline log was not preserved")
			}
		})
	}

	message := strings.Repeat("x", maxMessageChars+1)
	body, _ := json.Marshal(ChatRequest{Message: message})
	fa := newFakeAnthropic(t, textResponse("unexpected"))
	rec := postChat(t, newTestAgent(fa.client(), &fakeProvider{}, 3), string(body))
	if rec.Code != http.StatusRequestEntityTooLarge || !strings.Contains(rec.Body.String(), "100000-character") {
		t.Fatalf("oversized status/body = %d %s", rec.Code, rec.Body.String())
	}
	if len(fa.requests) != 0 {
		t.Fatalf("oversized input reached the model: %d calls", len(fa.requests))
	}

	t.Setenv("ANTHROPIC_CONTEXT_TOKENS", "20000")
	body, _ = json.Marshal(ChatRequest{Message: strings.Repeat("context evidence\n", 1000)})
	fa = newFakeAnthropic(t, textResponse("unexpected"))
	rec = postChat(t, newTestAgent(fa.client(), &fakeProvider{}, 3), string(body))
	if rec.Code != http.StatusRequestEntityTooLarge || !strings.Contains(rec.Body.String(), "no part of your input was sent") {
		t.Fatalf("context overflow status/body = %d %s", rec.Code, rec.Body.String())
	}
	if len(fa.requests) != 0 {
		t.Fatalf("context-overflow input reached the model: %d calls", len(fa.requests))
	}
}

// Only read-only tools may be offered to the model.
func TestOnlyReadOnlyToolsOffered(t *testing.T) {
	want := map[string]bool{
		"get_connection_state": true, "get_observability_registration": true,
		"get_assessment_state": true, "get_workload_state": true,
		"get_replication_state": true, "get_resource_stats": true, "list_evidence": true, "read_evidence": true, "search_runbooks": true,
	}
	for _, d := range toolDefinitions() {
		if !want[d.Name] {
			t.Fatalf("unexpected tool offered: %s", d.Name)
		}
		delete(want, d.Name)
	}
	if len(want) != 0 {
		t.Fatalf("tools missing: %v", want)
	}
}

// 3-8. Each read-only tool maps to the right authoritative route.
func TestReadOnlyTools(t *testing.T) {
	cases := []struct {
		name, tool, input, scope, wantPath string
		wantQuery                          map[string]string
	}{
		{"connection", "get_connection_state", `{}`, "kubernetes", "/api/v1/connection-info", map[string]string{"scope": "kubernetes"}},
		{"assessment", "get_assessment_state", `{}`, "docker", "/api/v1/assessment/scoreboard", nil},
		{"registration", "get_observability_registration", `{"database":"mongodb","tool":"pmm"}`, "kubernetes", "/api/v1/registration/status/mongodb/pmm", map[string]string{"scope": "kubernetes"}},
		{"workload", "get_workload_state", `{"database":"mysql"}`, "docker", "/api/v1/workload/status/mysql", map[string]string{"scope": "docker"}},
		{"replication", "get_replication_state", `{"database":"postgres"}`, "kubernetes", "/api/v1/platforms/kubernetes/replication/status/postgres", map[string]string{"scope": "kubernetes"}},
		{"stats", "get_resource_stats", `{}`, "docker", "/api/v1/stats/live", map[string]string{"scope": "docker"}},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			fa := newFakeAnthropic(t, toolUseResponse(toolUse("tu_1", tc.tool, tc.input)), textResponse("done"))
			p := &fakeProvider{}
			resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3),
				fmt.Sprintf(`{"message":"state?","scope":%q}`, tc.scope)))

			if len(p.calls) != 1 {
				t.Fatalf("provider calls = %d, want 1", len(p.calls))
			}
			if p.calls[0].path != tc.wantPath {
				t.Fatalf("path = %q, want %q", p.calls[0].path, tc.wantPath)
			}
			for k, v := range tc.wantQuery {
				if got := p.calls[0].query.Get(k); got != v {
					t.Fatalf("query %s = %q, want %q", k, got, v)
				}
			}
			if len(fa.requests) != 2 {
				t.Fatalf("anthropic calls = %d, want 2", len(fa.requests))
			}
			second := fa.requests[1]
			if second.Messages[len(second.Messages)-2].Role != "assistant" {
				t.Fatalf("assistant tool_use turn was not preserved")
			}
			results := lastToolResults(t, second)
			if len(results) != 1 || results[0].ToolUseID != "tu_1" || results[0].IsError {
				t.Fatalf("unexpected tool_result: %+v", results)
			}
			if !strings.Contains(results[0].Content, `"available":true`) ||
				!strings.Contains(results[0].Content, `"observed_at"`) {
				t.Fatalf("tool_result missing fact envelope: %s", results[0].Content)
			}
			if resp.Reply != "done" || len(resp.ToolCalls) != 1 {
				t.Fatalf("unexpected chat response: %+v", resp)
			}
		})
	}
}

func TestRegistrationResultCarriesTelemetryCaveat(t *testing.T) {
	fa := newFakeAnthropic(t, toolUseResponse(toolUse("tu_1", "get_observability_registration", `{"database":"mongodb","tool":"pmm"}`)), textResponse("done"))
	p := &fakeProvider{respond: func(string, url.Values) (int, []byte, error) {
		return 200, []byte(`{"registered":true}`), nil
	}}
	decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"x","scope":"kubernetes"}`))
	content := lastToolResults(t, fa.requests[1])[0].Content
	if !strings.Contains(content, "does NOT verify end-to-end telemetry") {
		t.Fatalf("registration result lacks telemetry caveat: %s", content)
	}
}

func TestReplicationOnDockerIsUnavailableNotCalled(t *testing.T) {
	fa := newFakeAnthropic(t, toolUseResponse(toolUse("tu_1", "get_replication_state", `{"database":"mysql"}`)), textResponse("done"))
	p := &fakeProvider{}
	decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"x","scope":"docker"}`))
	if len(p.calls) != 0 {
		t.Fatalf("replication route called under docker scope")
	}
	content := lastToolResults(t, fa.requests[1])[0].Content
	if !strings.Contains(content, `"available":false`) {
		t.Fatalf("expected unavailable result: %s", content)
	}
}

// 9. Invalid tool name (including former mutation tools).
func TestInvalidToolName(t *testing.T) {
	for _, name := range []string{"destroy_platform", "deploy_platform", "run_shell", ""} {
		t.Run(name, func(t *testing.T) {
			fa := newFakeAnthropic(t, toolUseResponse(toolUse("tu_1", name, `{}`)), textResponse("done"))
			p := &fakeProvider{}
			resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"x","scope":"docker"}`))
			if len(p.calls) != 0 {
				t.Fatalf("provider was called for invalid tool %q", name)
			}
			r := lastToolResults(t, fa.requests[1])[0]
			if !r.IsError || !strings.Contains(r.Content, "unknown or unavailable tool") {
				t.Fatalf("unexpected result: %+v", r)
			}
			if resp.Reply != "done" {
				t.Fatalf("loop did not continue to final answer")
			}
		})
	}
}

// 10. Invalid tool arguments.
func TestInvalidToolArguments(t *testing.T) {
	cases := []struct{ name, tool, input, scope, want string }{
		{"unknown database", "get_workload_state", `{"database":"oracle"}`, "docker", "unsupported database"},
		{"extra field", "get_workload_state", `{"database":"mysql","extra":1}`, "docker", "not accepted"},
		{"wrong type", "get_workload_state", `{"database":42}`, "docker", "invalid arguments"},
		{"missing required", "get_observability_registration", `{"database":"mysql"}`, "docker", "is required"},
		{"bad scope", "get_resource_stats", `{"scope":"mars"}`, "docker", "unsupported scope"},
		{"not an object", "get_resource_stats", `[1,2]`, "docker", "must be a JSON object"},
		{"assessment takes no args", "get_assessment_state", `{"database":"mysql"}`, "docker", "not accepted"},
		{"no scope anywhere", "get_workload_state", `{"database":"mysql"}`, "", "scope is required"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			fa := newFakeAnthropic(t, toolUseResponse(toolUse("tu_1", tc.tool, tc.input)), textResponse("done"))
			p := &fakeProvider{}
			body := `{"message":"x"}`
			if tc.scope != "" {
				body = fmt.Sprintf(`{"message":"x","scope":%q}`, tc.scope)
			}
			decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), body))
			if len(p.calls) != 0 {
				t.Fatalf("provider called despite invalid arguments")
			}
			r := lastToolResults(t, fa.requests[1])[0]
			if !r.IsError || !strings.Contains(r.Content, tc.want) {
				t.Fatalf("result = %+v, want error containing %q", r, tc.want)
			}
		})
	}
}

// 11. Tool execution failure.
func TestToolExecutionFailure(t *testing.T) {
	t.Run("provider error", func(t *testing.T) {
		fa := newFakeAnthropic(t, toolUseResponse(toolUse("tu_1", "get_resource_stats", `{}`)), textResponse("done"))
		p := &fakeProvider{respond: func(string, url.Values) (int, []byte, error) {
			return 0, nil, errors.New("boom")
		}}
		decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"x","scope":"docker"}`))
		r := lastToolResults(t, fa.requests[1])[0]
		if !r.IsError || !strings.Contains(r.Content, "boom") {
			t.Fatalf("result = %+v", r)
		}
	})
	t.Run("HTTP 500 is unavailable, not an error", func(t *testing.T) {
		fa := newFakeAnthropic(t, toolUseResponse(toolUse("tu_1", "get_resource_stats", `{}`)), textResponse("done"))
		p := &fakeProvider{respond: func(string, url.Values) (int, []byte, error) {
			return 500, []byte(`{"error":"kubectl failed"}`), nil
		}}
		decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"x","scope":"docker"}`))
		r := lastToolResults(t, fa.requests[1])[0]
		if r.IsError || !strings.Contains(r.Content, `"available":false`) || !strings.Contains(r.Content, `"http_status":500`) {
			t.Fatalf("result = %+v", r)
		}
	})
	t.Run("non-JSON body", func(t *testing.T) {
		fa := newFakeAnthropic(t, toolUseResponse(toolUse("tu_1", "get_resource_stats", `{}`)), textResponse("done"))
		p := &fakeProvider{respond: func(string, url.Values) (int, []byte, error) {
			return 200, []byte(`not json`), nil
		}}
		decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"x","scope":"docker"}`))
		r := lastToolResults(t, fa.requests[1])[0]
		if !strings.Contains(r.Content, `"available":false`) || !strings.Contains(r.Content, "non-JSON") {
			t.Fatalf("result = %+v", r)
		}
	})
	t.Run("Anthropic API error is surfaced, not fabricated", func(t *testing.T) {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(http.StatusTooManyRequests)
			_, _ = w.Write([]byte(`{"type":"error","error":{"type":"rate_limit_error","message":"slow down"}}`))
		}))
		defer srv.Close()
		c := &Client{apiKey: "k", model: "m", baseURL: srv.URL, maxTokens: 10, http: srv.Client()}
		rec := postChat(t, newTestAgent(c, &fakeProvider{}, 3), `{"message":"x"}`)
		if rec.Code != http.StatusBadGateway || !strings.Contains(rec.Body.String(), "slow down") {
			t.Fatalf("status = %d body = %s", rec.Code, rec.Body.String())
		}
	})
}

// 12. Multiple tool calls in one turn.
func TestMultipleToolCalls(t *testing.T) {
	fa := newFakeAnthropic(t,
		toolUseResponse(
			toolUse("tu_a", "get_assessment_state", `{}`),
			toolUse("tu_b", "get_workload_state", `{"database":"mongodb"}`),
		),
		textResponse("done"),
	)
	p := &fakeProvider{}
	resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"x","scope":"kubernetes"}`))
	if len(p.calls) != 2 {
		t.Fatalf("provider calls = %d, want 2", len(p.calls))
	}
	results := lastToolResults(t, fa.requests[1])
	if len(results) != 2 || results[0].ToolUseID != "tu_a" || results[1].ToolUseID != "tu_b" {
		t.Fatalf("results = %+v", results)
	}
	if len(resp.ToolCalls) != 2 {
		t.Fatalf("trace length = %d", len(resp.ToolCalls))
	}
}

func TestPerTurnToolCallLimit(t *testing.T) {
	var uses []ContentBlock
	for i := 0; i < maxToolCallsPerTurn+2; i++ {
		uses = append(uses, toolUse(fmt.Sprintf("tu_%d", i), "get_assessment_state", `{}`))
	}
	fa := newFakeAnthropic(t, toolUseResponse(uses...), textResponse("done"))
	p := &fakeProvider{}
	decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"x","scope":"docker"}`))
	if len(p.calls) != maxToolCallsPerTurn {
		t.Fatalf("provider calls = %d, want %d", len(p.calls), maxToolCallsPerTurn)
	}
	results := lastToolResults(t, fa.requests[1])
	if len(results) != maxToolCallsPerTurn+2 {
		t.Fatalf("every tool_use must get a tool_result; got %d", len(results))
	}
}

// 13. Tool-loop termination.
func TestToolLoopTermination(t *testing.T) {
	fa := newFakeAnthropic(t, toolUseResponse(toolUse("tu_x", "get_assessment_state", `{}`)))
	p := &fakeProvider{}
	resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"x","scope":"docker"}`))
	if !resp.Truncated {
		t.Fatalf("expected truncated response")
	}
	if len(fa.requests) != 3 {
		t.Fatalf("anthropic calls = %d, want 3", len(fa.requests))
	}
	if resp.Iterations != 3 {
		t.Fatalf("iterations = %d, want 3", resp.Iterations)
	}
}

// 14. Credential fields never appear in tool results or the chat response.
func TestCredentialsNeverInToolResults(t *testing.T) {
	body := `{
	  "databases":[{"name":"pg","password":"s3cr3t-pw",
	    "connection":"postgres://admin:s3cr3t-url@db:5432/app",
	    "dsn":"host=db password=s3cr3t-dsn sslmode=disable",
	    "nested":{"api_key":"s3cr3t-key","Token":"s3cr3t-tok","license_key":"s3cr3t-lic"}}],
	  "observability":{"newrelic":{"licenseKey":"s3cr3t-nr"},"splunk":{"hec_token":"s3cr3t-hec"},
	    "pmm":{"url":"https://admin:s3cr3t-pmm@localhost:18443","username":"admin"}}
	}`
	fa := newFakeAnthropic(t, toolUseResponse(toolUse("tu_1", "get_connection_state", `{}`)), textResponse("done"))
	p := &fakeProvider{respond: func(string, url.Values) (int, []byte, error) { return 200, []byte(body), nil }}
	rec := postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"x","scope":"docker"}`)
	decodeChat(t, rec)

	content := lastToolResults(t, fa.requests[1])[0].Content
	for _, haystack := range []string{content, rec.Body.String()} {
		if strings.Contains(haystack, "s3cr3t") {
			t.Fatalf("secret leaked: %s", haystack)
		}
	}
	for _, kept := range []string{`"name":"pg"`, `"username":"admin"`, "localhost:18443"} {
		if !strings.Contains(content, kept) {
			t.Fatalf("non-secret field %s was lost: %s", kept, content)
		}
	}
}

func TestInvalidChatRequests(t *testing.T) {
	a := newTestAgent(&Client{}, &fakeProvider{}, 3)
	for _, body := range []string{`{}`, `{"message":"   "}`, `not json`, `{"message":"x","scope":"mars"}`} {
		if rec := postChat(t, a, body); rec.Code != http.StatusBadRequest {
			t.Fatalf("body %s: status = %d, want 400", body, rec.Code)
		}
	}
}

func TestBuildMessagesAlternatesAndStartsWithUser(t *testing.T) {
	msgs := buildMessages([]ChatTurn{
		{Role: "assistant", Content: "leading assistant turn is dropped"},
		{Role: "user", Content: "a"},
		{Role: "user", Content: "b"},
		{Role: "system", Content: "ignored"},
		{Role: "assistant", Content: "c"},
	}, "d")
	if len(msgs) != 3 || msgs[0].Role != "user" || msgs[1].Role != "assistant" || msgs[2].Role != "user" {
		t.Fatalf("unexpected messages: %+v", msgs)
	}
	if msgs[0].Content[0].Text != "a\n\nb" {
		t.Fatalf("consecutive user turns not merged: %q", msgs[0].Content[0].Text)
	}
}

func TestEngineProviderRejectsDisallowedPaths(t *testing.T) {
	p := &engineProvider{engine: gin.New()}
	for _, path := range []string{"/api/v1/ai/chat", "/healthz", "/etc/passwd"} {
		if _, _, err := p.Get(context.Background(), path, nil); err == nil {
			t.Fatalf("path %q was allowed", path)
		}
	}
}

func TestEngineProviderServesInProcess(t *testing.T) {
	r := gin.New()
	r.GET("/api/v1/assessment/scoreboard", func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{"scope": c.Request.URL.Query().Get("scope")})
	})
	p := &engineProvider{engine: r}
	code, body, err := p.Get(context.Background(), "/api/v1/assessment/scoreboard", url.Values{"scope": {"docker"}})
	if err != nil || code != 200 || !strings.Contains(string(body), `"docker"`) {
		t.Fatalf("code=%d body=%s err=%v", code, body, err)
	}
}

// Regression: models may return "thinking" blocks (with "thinking" text and a
// "signature") before tool_use. They must be echoed back verbatim, or the API
// rejects the follow-up request with "thinking.thinking: Field required".
func TestThinkingBlocksEchoedVerbatim(t *testing.T) {
	var thinking ContentBlock
	if err := json.Unmarshal([]byte(`{"type":"thinking","thinking":"check registration","signature":"sig-abc123"}`), &thinking); err != nil {
		t.Fatal(err)
	}
	var redacted ContentBlock
	if err := json.Unmarshal([]byte(`{"type":"redacted_thinking","data":"opaque-xyz"}`), &redacted); err != nil {
		t.Fatal(err)
	}
	fa := newFakeAnthropic(t,
		toolUseResponse(thinking, redacted, toolUse("tu_1", "get_assessment_state", `{}`)),
		textResponse("done"),
	)
	p := &fakeProvider{}
	decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 3), `{"message":"x","scope":"docker"}`))

	second := fa.requests[1]
	assistant := second.Messages[len(second.Messages)-2]
	encoded, err := json.Marshal(assistant)
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{`"thinking":"check registration"`, `"signature":"sig-abc123"`, `"data":"opaque-xyz"`, `"type":"tool_use"`} {
		if !strings.Contains(string(encoded), want) {
			t.Fatalf("assistant turn not echoed verbatim; missing %s in %s", want, encoded)
		}
	}
}

func TestNilAssistantContentDoesNotSendFollowupRequest(t *testing.T) {
	empty := MessagesResponse{Type: "message", Role: "assistant", StopReason: "end_turn"}
	fa := newFakeAnthropic(t, empty)
	p := &fakeProvider{}
	resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 4), `{"message":"Test empty response"}`))
	if len(fa.requests) != 1 {
		t.Fatalf("Anthropic calls = %d, want 1; empty response must not trigger a follow-up", len(fa.requests))
	}
	want := "The model returned an empty response. No answer was generated and no follow-up request was sent."
	if resp.Reply != want {
		t.Fatalf("reply = %q, want %q", resp.Reply, want)
	}
}

func TestPauseTurnWithoutContentDoesNotSendFollowupRequest(t *testing.T) {
	emptyPause := MessagesResponse{Type: "message", Role: "assistant", StopReason: "pause_turn"}
	fa := newFakeAnthropic(t, emptyPause)
	p := &fakeProvider{}
	resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 4), `{"message":"Test empty pause"}`))
	if len(fa.requests) != 1 {
		t.Fatalf("Anthropic calls = %d, want 1; empty pause must not trigger a follow-up", len(fa.requests))
	}
	want := "The model paused without returning content. No follow-up request was sent."
	if resp.Reply != want {
		t.Fatalf("reply = %q, want %q", resp.Reply, want)
	}
}

func TestAppendAssistantSkipsEmptyContent(t *testing.T) {
	for name, content := range map[string][]ContentBlock{
		"nil":   nil,
		"empty": {},
	} {
		t.Run(name, func(t *testing.T) {
			messages := []Message{{Role: "user", Content: []ContentBlock{{Type: "text", Text: "prompt"}}}}
			got := appendAssistant(messages, content)
			if len(got) != 1 || got[0].Role != "user" {
				t.Fatalf("empty assistant content changed message sequence: %#v", got)
			}
			wire, err := json.Marshal(got)
			if err != nil {
				t.Fatalf("marshal messages: %v", err)
			}
			if strings.Contains(string(wire), `"content":null`) {
				t.Fatalf("serialized messages contain content:null: %s", wire)
			}
		})
	}
}

func TestEmptyRefusalReturnsExplicitRefusalWithoutFollowup(t *testing.T) {
	refusal := MessagesResponse{Type: "message", Role: "assistant", StopReason: "refusal"}
	fa := newFakeAnthropic(t, refusal)
	p := &fakeProvider{}
	resp := decodeChat(t, postChat(t, newTestAgent(fa.client(), p, 4), `{"message":"Request database administrator credentials"}`))

	if len(fa.requests) != 1 {
		t.Fatalf("Anthropic calls = %d, want 1; an explicit refusal must not trigger a follow-up", len(fa.requests))
	}
	if len(resp.ToolCalls) != 0 {
		t.Fatalf("tool calls = %d, want 0 after an explicit refusal", len(resp.ToolCalls))
	}
	want := "I can't help retrieve, disclose, or guess database administrator credentials. I can help investigate the deployment using authorised, redacted diagnostic evidence."
	if resp.Reply != want {
		t.Fatalf("reply = %q, want explicit refusal %q", resp.Reply, want)
	}
}
