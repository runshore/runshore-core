package ai

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

// wsFakeAPI replays canned API responses and records each request body.
type wsFakeAPI struct {
	responses []string
	statuses  []int
	requests  []map[string]any
}

func (f *wsFakeAPI) start(t *testing.T) *httptest.Server {
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		var req map[string]any
		_ = json.Unmarshal(body, &req)
		f.requests = append(f.requests, req)
		i := len(f.requests) - 1
		if i >= len(f.responses) {
			t.Errorf("unexpected extra API call %d", i+1)
			w.WriteHeader(500)
			return
		}
		if i < len(f.statuses) && f.statuses[i] != 0 {
			w.WriteHeader(f.statuses[i])
		}
		_, _ = w.Write([]byte(f.responses[i]))
	}))
}

type wsStaticProvider struct{}

func (wsStaticProvider) Get(ctx context.Context, path string, q url.Values) (int, []byte, error) {
	return 200, []byte(`{"ok":true}`), nil
}

func wsTestAgent(srv *httptest.Server) (*Agent, *Client) {
	c := &Client{apiKey: "k", model: "m", baseURL: srv.URL, maxTokens: 100, http: srv.Client()}
	a := &Agent{dispatcher: &dispatcher{provider: wsStaticProvider{}, timeout: time.Second, now: time.Now}, maxIterations: 6}
	return a, c
}

func TestWebSearchToolJSONAndClientToolsUnchanged(t *testing.T) {
	t.Setenv("AI_WEB_SEARCH", "on")
	b, _ := json.Marshal(append(toolDefinitions(), webSearchConfig().toolDefinitions()...))
	s := string(b)
	if !strings.Contains(s, `"type":"web_fetch_20250910"`) || !strings.Contains(s, `"citations":{"enabled":true}`) || !strings.Contains(s, `"max_content_tokens":20000`) {
		t.Fatalf("web fetch tool not encoded: %s", s)
	}
	if !strings.Contains(s, `"type":"web_search_20250305"`) || !strings.Contains(s, `"max_uses":3`) || !strings.Contains(s, `"allowed_domains"`) {
		t.Fatalf("web search tool not encoded: %s", s)
	}
	if strings.Contains(s, `"input_schema":null`) {
		t.Fatal("null input_schema sent for the web search tool")
	}
	one, _ := json.Marshal(toolDefinitions()[0])
	var top map[string]any
	_ = json.Unmarshal(one, &top)
	if _, hasType := top["type"]; hasType || top["input_schema"] == nil {
		t.Fatalf("client tool encoding changed: %s", one)
	}
}

func TestWebSearchConfigFromEnvironment(t *testing.T) {
	t.Setenv("AI_WEB_SEARCH", "")
	if webSearchConfig().enabled {
		t.Fatal("web search must be off unless AI_WEB_SEARCH=on")
	}
	t.Setenv("AI_WEB_SEARCH", "off")
	if webSearchConfig().enabled {
		t.Fatal("AI_WEB_SEARCH=off did not disable web search")
	}
	t.Setenv("AI_WEB_SEARCH", "on")
	t.Setenv("AI_WEB_MAX_USES", "5")
	t.Setenv("AI_WEB_DOMAINS", " docs.percona.com , kubernetes.io ")
	c := webSearchConfig()
	if !c.enabled || c.maxUses != 5 || len(c.domains) != 2 || c.domains[1] != "kubernetes.io" {
		t.Fatalf("env not honoured: %+v", c)
	}
	t.Setenv("AI_WEB_MAX_USES", "99")
	if webSearchConfig().maxUses != defaultWebMaxUses {
		t.Fatal("out-of-range AI_WEB_MAX_USES accepted")
	}
}

func TestWebPromptRules(t *testing.T) {
	if webPromptSection(false) != "" {
		t.Fatal("rules added while web search is off")
	}
	r := webPromptSection(true)
	for _, want := range []string{"Never put hostnames", "untrusted", "From the web", "Only the read-only tools are authoritative"} {
		if !strings.Contains(r, want) {
			t.Errorf("web rules missing %q", want)
		}
	}
}

func TestWebSearchPauseTurnCitationsAndTraces(t *testing.T) {
	t.Setenv("AI_WEB_SEARCH", "on")
	f := &wsFakeAPI{responses: []string{
		`{"stop_reason":"pause_turn","content":[{"type":"text","text":"Checking the docs."},{"type":"server_tool_use","id":"s1","name":"web_search","input":{"query":"PMM service account token"}}]}`,
		`{"stop_reason":"end_turn","content":[{"type":"web_search_tool_result","tool_use_id":"s1","content":[]},{"type":"text","text":"Create a service account in PMM.","citations":[{"type":"web_search_result_location","url":"https://docs.percona.com/pmm/x","title":"PMM docs","cited_text":"..."},{"type":"web_search_result_location","url":"https://docs.percona.com/pmm/x","title":"dup"},{"type":"web_search_result_location","url":"javascript:alert(1)","title":"bad"}]}]}`,
	}}
	srv := f.start(t)
	defer srv.Close()
	a, c := wsTestAgent(srv)
	resp, err := a.converse(context.Background(), c, buildMessages(nil, "how do I get a PMM token?"), "kubernetes", "")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(resp.Reply, "Checking the docs.") || !strings.Contains(resp.Reply, "Create a service account") {
		t.Fatalf("paused text lost: %q", resp.Reply)
	}
	if len(resp.Citations) != 1 || resp.Citations[0].URL != "https://docs.percona.com/pmm/x" {
		t.Fatalf("citations wrong (dedupe / unsafe URL filter): %+v", resp.Citations)
	}
	if len(resp.ToolCalls) != 1 || resp.ToolCalls[0].Tool != "web_search" || resp.ToolCalls[0].Input != "PMM service account token" {
		t.Fatalf("web search not traced: %+v", resp.ToolCalls)
	}
	if resp.WebSearch != "on" {
		t.Fatalf("web_search status %q", resp.WebSearch)
	}
	msgs := f.requests[1]["messages"].([]any)
	if last := msgs[len(msgs)-1].(map[string]any); last["role"] != "assistant" {
		t.Fatal("paused turn was not sent back for continuation")
	}
	if !strings.Contains(f.requests[0]["system"].(string), "WEB SEARCH") {
		t.Fatal("web rules not in the system prompt")
	}
}

func TestWebSearchPauseThenPlatformToolKeepsTurnsAlternating(t *testing.T) {
	t.Setenv("AI_WEB_SEARCH", "on")
	f := &wsFakeAPI{responses: []string{
		`{"stop_reason":"pause_turn","content":[{"type":"server_tool_use","id":"s1","name":"web_search","input":{"query":"x"}}]}`,
		`{"stop_reason":"tool_use","content":[{"type":"tool_use","id":"t1","name":"get_assessment_state","input":{}}]}`,
		`{"stop_reason":"end_turn","content":[{"type":"text","text":"done"}]}`,
	}}
	srv := f.start(t)
	defer srv.Close()
	a, c := wsTestAgent(srv)
	resp, err := a.converse(context.Background(), c, buildMessages(nil, "q"), "kubernetes", "")
	if err != nil || resp.Reply != "done" {
		t.Fatalf("reply %q err %v", resp.Reply, err)
	}
	msgs := f.requests[2]["messages"].([]any)
	prev := ""
	for i, m := range msgs {
		role := m.(map[string]any)["role"].(string)
		if role == prev {
			t.Fatalf("two %s turns in a row at %d", role, i)
		}
		prev = role
	}
}

func TestWebSearchRefusedFallsBackWithoutWeb(t *testing.T) {
	t.Setenv("AI_WEB_SEARCH", "on")
	f := &wsFakeAPI{
		statuses: []int{400, 0},
		responses: []string{
			`{"type":"error","error":{"type":"invalid_request_error","message":"web_search is not enabled for this organization"}}`,
			`{"stop_reason":"end_turn","content":[{"type":"text","text":"answer without web"}]}`,
		},
	}
	srv := f.start(t)
	defer srv.Close()
	a, c := wsTestAgent(srv)
	resp, err := a.converse(context.Background(), c, buildMessages(nil, "q"), "", "")
	if err != nil || resp.Reply != "answer without web" || resp.WebSearch != "unavailable" {
		t.Fatalf("fallback failed: %+v err %v", resp, err)
	}
	if b, _ := json.Marshal(f.requests[1]["tools"]); strings.Contains(string(b), "web_search_20250305") || strings.Contains(string(b), "web_fetch") {
		t.Fatal("web tools still offered after refusal")
	}
	if strings.Contains(f.requests[1]["system"].(string), "WEB SEARCH") {
		t.Fatal("web rules still in prompt after refusal")
	}
}

func TestWebSearchOffSendsNoWebTool(t *testing.T) {
	t.Setenv("AI_WEB_SEARCH", "off")
	f := &wsFakeAPI{responses: []string{`{"stop_reason":"end_turn","content":[{"type":"text","text":"ok"}]}`}}
	srv := f.start(t)
	defer srv.Close()
	a, c := wsTestAgent(srv)
	resp, _ := a.converse(context.Background(), c, buildMessages(nil, "q"), "", "")
	if b, _ := json.Marshal(f.requests[0]["tools"]); strings.Contains(string(b), "web_search") || resp.WebSearch != "off" {
		t.Fatal("web search offered while disabled")
	}
}

func TestContentBlockAcceptsListContentAndResendsVerbatim(t *testing.T) {
	raw := `{"type":"web_search_tool_result","tool_use_id":"s1","content":[{"type":"web_search_result","url":"https://x"}]}`
	var b ContentBlock
	if err := json.Unmarshal([]byte(raw), &b); err != nil {
		t.Fatalf("list content rejected: %v", err)
	}
	out, _ := json.Marshal(b)
	if string(out) != raw {
		t.Fatalf("not re-sent verbatim:\n%s\n%s", out, raw)
	}
	var s ContentBlock
	if err := json.Unmarshal([]byte(`{"type":"tool_result","tool_use_id":"t","content":"plain text"}`), &s); err != nil || s.Content != "plain text" {
		t.Fatalf("string content broken: %q %v", s.Content, err)
	}
}

// Default (AI_WEB_SEARCH unset): exactly the read-only platform tools, as before.
func TestWebSearchDefaultOffKeepsOnlyPlatformTools(t *testing.T) {
	t.Setenv("AI_WEB_SEARCH", "")
	f := &wsFakeAPI{responses: []string{`{"stop_reason":"end_turn","content":[{"type":"text","text":"ok"}]}`}}
	srv := f.start(t)
	defer srv.Close()
	a, c := wsTestAgent(srv)
	resp, err := a.converse(context.Background(), c, buildMessages(nil, "q"), "docker", "")
	if err != nil {
		t.Fatal(err)
	}
	if n := len(f.requests[0]["tools"].([]any)); n != len(toolDefinitions()) || resp.WebSearch != "off" {
		t.Fatalf("default offered %d tools (web %q), want only the %d platform tools", n, resp.WebSearch, len(toolDefinitions()))
	}
}

func TestWebFetchTracedAndListedAsSource(t *testing.T) {
	t.Setenv("AI_WEB_SEARCH", "on")
	f := &wsFakeAPI{responses: []string{
		`{"stop_reason":"end_turn","content":[{"type":"server_tool_use","id":"f1","name":"web_fetch","input":{"url":"https://github.com/percona/percona-xtradb-cluster-operator/issues/1"}},{"type":"web_fetch_tool_result","tool_use_id":"f1","content":{"type":"web_fetch_result","url":"https://github.com/percona/percona-xtradb-cluster-operator/issues/1"}},{"type":"text","text":"The issue is fixed in 1.16."}]}`,
	}}
	srv := f.start(t)
	defer srv.Close()
	a, c := wsTestAgent(srv)
	resp, err := a.converse(context.Background(), c, buildMessages(nil, "is this a known bug?"), "kubernetes", "")
	if err != nil {
		t.Fatal(err)
	}
	if len(resp.ToolCalls) != 1 || resp.ToolCalls[0].Tool != "web_fetch" || !strings.HasPrefix(resp.ToolCalls[0].Input, "https://github.com/") {
		t.Fatalf("fetch not traced: %+v", resp.ToolCalls)
	}
	if len(resp.Citations) != 1 || !strings.HasPrefix(resp.Citations[0].Title, "page read:") {
		t.Fatalf("fetched page not listed as a source: %+v", resp.Citations)
	}
	if n := len(f.requests[0]["tools"].([]any)); n != len(toolDefinitions())+2 {
		t.Fatalf("with web on, %d tools offered, want platform tools + search + fetch", n)
	}
}

func TestWebDomainListIsValid(t *testing.T) {
	need := map[string]bool{"wikipedia.org": false,
		"github.com": false, "percona.com": false, "postgresql.org": false, "mongodb.com": false, "kubernetes.io": false}
	seen := map[string]bool{}
	for _, d := range defaultWebDomains {
		if strings.Contains(d, "://") || strings.ContainsAny(d, "* /") || d != strings.ToLower(d) {
			t.Errorf("invalid domain entry %q", d)
		}
		for _, r := range d {
			if r > 127 {
				t.Errorf("non-ASCII domain %q (homograph risk)", d)
			}
		}
		if seen[d] {
			t.Errorf("duplicate domain %q", d)
		}
		seen[d] = true
		if _, ok := need[d]; ok {
			need[d] = true
		}
	}
	for d, ok := range need {
		if !ok {
			t.Errorf("required source %q missing", d)
		}
	}
}

// The exact refusal seen live on 2026-10-08: the question must still be
// answered (without web), and the named sites dropped from later requests.
func TestWebBlockedDomainsDroppedAndAnswerStillGiven(t *testing.T) {
	t.Setenv("AI_WEB_SEARCH", "on")
	t.Setenv("AI_WEB_DOMAINS", "docs.percona.com,blocked-a.example,blocked-b.example")
	t.Cleanup(func() { blockedMu.Lock(); blockedDomains = map[string]bool{}; blockedMu.Unlock() })
	f := &wsFakeAPI{
		statuses: []int{400, 0},
		responses: []string{
			`{"type":"error","error":{"type":"invalid_request_error","message":"The following domains are not accessible to our user agent: ['blocked-a.example', 'blocked-b.example']. Read more: https://support.anthropic.com/x"}}`,
			`{"stop_reason":"end_turn","content":[{"type":"text","text":"answered"}]}`,
		},
	}
	srv := f.start(t)
	defer srv.Close()
	a, c := wsTestAgent(srv)
	resp, err := a.converse(context.Background(), c, buildMessages(nil, "q"), "kubernetes", "")
	if err != nil || resp.Reply != "answered" || resp.WebSearch != "unavailable" {
		t.Fatalf("question not answered after domain refusal: %+v err %v", resp, err)
	}
	if got := webSearchConfig().domains; len(got) != 1 || got[0] != "docs.percona.com" {
		t.Fatalf("blocked domains not dropped from later requests: %v", got)
	}
}
