package ai

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"time"
	"unicode/utf16"

	"github.com/gin-gonic/gin"
)

const (
	maxToolIterations    = 6
	maxToolCallsPerTurn  = 8
	maxHistoryTurns      = 20
	maxAnswerTokens      = 4096
	noTextResponse       = "The model returned no text response."
	finalAnswerNudge     = "The previous model turn ended without a text answer. Provide the final answer now using only the evidence and tool results already available. Do not make additional tool calls. If the evidence is insufficient, state what is missing."
	answerCutoffNote     = "[Note: The model reached its output token limit; this answer may be incomplete.]"
	maxMessageChars      = 100000
	maxChatBodyBytes     = 4 << 20
	defaultContextTokens = 200000
	toolCallTimeout      = 30 * time.Second
	chatTimeout          = 3 * time.Minute
)

// Agent runs the bounded Anthropic tool_use / tool_result loop.
type Agent struct {
	newClient     func() (*Client, error)
	dispatcher    *dispatcher
	maxIterations int
}

// RegisterRoutes wires POST /api/v1/ai/chat. Read-only tools are served
// in-process through the same gin engine (no localhost networking), so they
// reuse the existing authoritative route handlers and their contracts exactly.
func RegisterRoutes(r *gin.Engine) {
	agent := &Agent{
		newClient: NewClientFromEnv,
		dispatcher: &dispatcher{
			provider: &engineProvider{engine: r},
			timeout:  toolCallTimeout,
			now:      time.Now,
			rag:      newRAGRuntime(),
		},
		maxIterations: maxToolIterations,
	}
	r.POST("/api/v1/ai/chat", agent.handleChat)
	// Which search is in use (keywords, or keywords + meaning). Read-only; see search_status.go.
	r.GET("/api/v1/ai/search-status", func(c *gin.Context) { c.JSON(http.StatusOK, agent.dispatcher.rag.searchStatus()) })
	registerChatHistoryRoutes(r, newChatStore(chatHistoryDir())) // saved chats: chat_history.go
	registerLearnRoutes(r)                                       // LEARN library: learn.go

	// Contract approval (carried over unchanged from the previous AI routes).
	// Future: load runtime/database-architect/<run-id>/database-contract.yaml,
	// mark it approved and persist it. Approval never performs deployment;
	// deployment only happens through the platform lifecycle REST endpoints.
	r.POST("/api/v1/ai/contract/:id/approve", func(c *gin.Context) {
		c.JSON(http.StatusNotImplemented, gin.H{"error": "not yet implemented"})
	})
}

func (a *Agent) handleChat(c *gin.Context) {
	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, maxChatBodyBytes)
	var req ChatRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		var maxBytesErr *http.MaxBytesError
		if errors.As(err, &maxBytesErr) {
			c.JSON(http.StatusRequestEntityTooLarge, gin.H{"error": "request body is too large; Ask AI accepts messages up to 100,000 characters"})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid request body"})
		return
	}

	if strings.TrimSpace(req.Message) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "message is required"})
		return
	}
	if utf16Length(req.Message) > maxMessageChars {
		c.JSON(http.StatusRequestEntityTooLarge, gin.H{"error": fmt.Sprintf("message exceeds the %d-character Ask AI limit", maxMessageChars)})
		return
	}

	scope := strings.ToLower(strings.TrimSpace(req.Scope))
	if scope != "" && !containsString(validScopes, scope) {
		c.JSON(http.StatusBadRequest, gin.H{"error": fmt.Sprintf("unsupported scope %q", scope)})
		return
	}
	database := normalizeDatabase(strings.ToLower(strings.TrimSpace(req.Database)))
	if database == "none" {
		database = ""
	}
	if database != "" && !containsString(validDatabases, database) {
		c.JSON(http.StatusBadRequest, gin.H{"error": fmt.Sprintf("unsupported database %q", database)})
		return
	}

	// LEARN tutor mode (teaching.go): validated before any model call.
	tutor, err := learnPromptSection(req.Learn)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	client, err := a.newClient()
	if err != nil {
		status := http.StatusInternalServerError
		if errors.Is(err, ErrMissingAPIKey) || errors.Is(err, ErrMissingModel) {
			status = http.StatusServiceUnavailable
		}
		c.JSON(status, gin.H{"error": err.Error()})
		return
	}
	contextLimit := configuredContextTokens()
	if estimatedMessageTokens(req.History, req.Message) > contextLimit {
		c.JSON(http.StatusRequestEntityTooLarge, gin.H{"error": fmt.Sprintf("the complete message and conversation history are estimated to exceed the configured model context of %d tokens; no part of your input was sent. Start a new chat or reduce the pasted log", contextLimit)})
		return
	}

	ctx, cancel := context.WithTimeout(c.Request.Context(), chatTimeout)
	defer cancel()

	resp, err := a.converse(ctx, client, buildMessages(req.History, req.Message), scope, database, tutor)
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, resp)
}

// converse runs: model -> (tool_use -> read-only tool -> tool_result -> model)*
// bounded by maxIterations model calls. extraSystem (optional) is appended to
// the system prompt, e.g. the LEARN tutor section from teaching.go.
func (a *Agent) converse(ctx context.Context, client *Client, messages []Message, scope, database string, extraSystem ...string) (*ChatResponse, error) {
	extra := strings.Join(extraSystem, "")
	resp := &ChatResponse{
		Model:           client.Model(),
		Scope:           scope,
		ToolCalls:       []ToolTrace{},
		ProposedActions: []ProposedAction{},
	}
	web := webSearchConfig()
	system := systemPrompt(scope, database) + extra + webPromptSection(web.enabled)
	tools := toolDefinitions()
	resp.WebSearch = "off"
	if web.enabled {
		tools = append(tools, web.toolDefinitions()...)
		resp.WebSearch = "on"
	}
	var carried []ContentBlock // text from paused (pause_turn) responses
	seen := map[string]bool{}
	var knowledge knowledgeCollector
	finalAnswerNudgeUsed := false
	answerWasCutOff := false

	for iteration := 1; iteration <= a.maxIterations; iteration++ {
		resp.Iterations = iteration

		out, err := client.CreateMessage(ctx, MessagesRequest{Model: client.Model(), MaxTokens: maxAnswerTokens, System: system, Messages: messages, Tools: tools})
		if err != nil && web.enabled && isWebSearchUnavailable(err) {
			// Web search refused (disabled for the organisation or model):
			// answer without it rather than failing.
			web.enabled = false
			resp.WebSearch = "unavailable"
			system = systemPrompt(scope, database) + extra
			tools = toolDefinitions()
			out, err = client.CreateMessage(ctx, MessagesRequest{Model: client.Model(), MaxTokens: maxAnswerTokens, System: system, Messages: messages, Tools: tools})
		}
		if err != nil {
			return nil, err
		}
		resp.ToolCalls = append(resp.ToolCalls, webSearchTraces(out.Content)...)
		resp.Citations = collectCitations(out.Content, seen, resp.Citations)
		resp.Citations = fetchedPages(out.Content, seen, resp.Citations)

		if out.StopReason == "pause_turn" {
			// A pause without content cannot be continued: appending it would
			// create an assistant message with JSON content:null.
			if len(out.Content) == 0 {
				resp.Reply = "The model paused without returning content. No follow-up request was sent."
				return resp, nil
			}
			// A long server-side web search paused the turn: send it back
			// unchanged so the model continues where it stopped.
			carried = append(carried, out.Content...)
			messages = appendAssistant(messages, out.Content)
			continue
		}

		var toolUses []ContentBlock
		for _, block := range out.Content {
			if block.Type == "tool_use" {
				toolUses = append(toolUses, block)
			}
		}

		if out.StopReason != "tool_use" || len(toolUses) == 0 {
			finalContent := append(carried, out.Content...)
			answer := collectText(finalContent)
			// Anthropic can explicitly refuse a request without returning content blocks.
			// Preserve that refusal instead of treating it as an ordinary empty answer.
			if answer == noTextResponse && out.StopReason == "refusal" {
				resp.Reply = "I can't help retrieve, disclose, or guess database administrator credentials. I can help investigate the deployment using authorised, redacted diagnostic evidence."
				return resp, nil
			}
			if out.StopReason == "max_tokens" {
				answerWasCutOff = true
			}
			if answer == noTextResponse && !finalAnswerNudgeUsed {
				// Do not send a nil/empty assistant content array back to Anthropic.
				// Thinking-only responses remain eligible for the existing nudge.
				if len(finalContent) == 0 {
					resp.Reply = "The model returned an empty response. No answer was generated and no follow-up request was sent."
					return resp, nil
				}
				finalAnswerNudgeUsed = true
				messages = appendAssistant(messages, finalContent)
				messages = append(messages, Message{Role: "user", Content: []ContentBlock{{Type: "text", Text: finalAnswerNudge}}})
				carried = nil
				continue
			}
			if answer == noTextResponse {
				answer = "The model did not provide a text response after one retry. No unsupported answer has been fabricated."
			}
			if answerWasCutOff {
				answer = strings.TrimSpace(answer) + "\n\n" + answerCutoffNote
			}
			resp.Reply = answer
			resp.KnowledgeSources, resp.UnverifiedSources = knowledge.finish(answer)
			resp.EvidenceStrength = knowledge.evidenceStrength()
			return resp, nil
		}
		carried = nil

		messages = appendAssistant(messages, out.Content)

		results := make([]ContentBlock, 0, len(toolUses))
		for i, use := range toolUses {
			if i >= maxToolCallsPerTurn {
				resp.ToolCalls = append(resp.ToolCalls, ToolTrace{
					Tool:  use.Name,
					Input: strings.TrimSpace(string(use.Input)),
					Error: "not executed: per-turn tool call limit reached",
				})
				results = append(results, ContentBlock{
					Type:      "tool_result",
					ToolUseID: use.ID,
					Content:   `{"available":false,"error":"per-turn tool call limit reached; not executed"}`,
					IsError:   true,
				})
				continue
			}

			content, isError, trace := a.dispatcher.executeWithContext(ctx, use.Name, use.Input, scope, database)
			resp.ToolCalls = append(resp.ToolCalls, trace)
			if use.Name == "search_runbooks" && !isError {
				knowledge.add(content)
			}
			results = append(results, ContentBlock{
				Type:      "tool_result",
				ToolUseID: use.ID,
				Content:   content,
				IsError:   isError,
			})
		}

		messages = append(messages, Message{Role: "user", Content: results})
	}

	resp.Truncated = true
	resp.Reply = fmt.Sprintf(
		"I stopped after %d model turns without reaching a final answer (tool-call limit). "+
			"The read-only tool calls made so far are listed; no conclusion has been drawn from them.",
		a.maxIterations,
	)
	return resp, nil
}

// buildMessages converts plain-text history into valid alternating turns that
// start with the user, then appends the new user message.
func buildMessages(history []ChatTurn, message string) []Message {
	if len(history) > maxHistoryTurns {
		history = history[len(history)-maxHistoryTurns:]
	}

	var messages []Message
	appendText := func(role, text string) {
		text = strings.TrimSpace(text)
		if text == "" {
			return
		}
		if n := len(messages); n > 0 && messages[n-1].Role == role {
			messages[n-1].Content[0].Text += "\n\n" + text
			return
		}
		messages = append(messages, Message{Role: role, Content: []ContentBlock{{Type: "text", Text: text}}})
	}

	for _, turn := range history {
		role := strings.ToLower(strings.TrimSpace(turn.Role))
		if role != "user" && role != "assistant" {
			continue
		}
		if len(messages) == 0 && role != "user" {
			continue
		}
		appendText(role, turn.Content)
	}
	if message != "" {
		if n := len(messages); n > 0 && messages[n-1].Role == "user" {
			messages[n-1].Content[0].Text += "\n\n" + message
		} else {
			messages = append(messages, Message{Role: "user", Content: []ContentBlock{{Type: "text", Text: message}}})
		}
	}
	return messages
}

func utf16Length(s string) int {
	n := 0
	for _, r := range s {
		n += len(utf16.Encode([]rune{r}))
	}
	return n
}

// The configured model identifier does not expose its context window through
// the Messages API. Deployments may set ANTHROPIC_CONTEXT_TOKENS to the model's
// documented limit; the default matches the standard 200k Claude context.
func configuredContextTokens() int {
	value := strings.TrimSpace(setting("ANTHROPIC_CONTEXT_TOKENS"))
	if value == "" {
		return defaultContextTokens
	}
	var limit int
	if _, err := fmt.Sscanf(value, "%d", &limit); err != nil || limit <= 0 {
		return defaultContextTokens
	}
	return limit
}

// Count each Unicode code point as at least one token, then allow 20% for
// prompt/tool schema and tokenization variance. This is deliberately
// conservative and never changes or truncates the submitted message.
func estimatedMessageTokens(history []ChatTurn, message string) int {
	characters := utf16Length(message)
	for _, turn := range history {
		characters += utf16Length(turn.Content)
	}
	return (characters*6)/5 + 10000
}

func collectText(blocks []ContentBlock) string {
	var parts []string
	for _, block := range blocks {
		if block.Type == "text" && strings.TrimSpace(block.Text) != "" {
			parts = append(parts, block.Text)
		}
	}
	if len(parts) == 0 {
		return noTextResponse
	}
	return strings.Join(parts, "\n")
}

// engineProvider serves read-only tool calls in-process by dispatching a GET
// through the same gin engine. There is no TCP connection back to the server;
// the existing route handlers and their response contracts are reused as-is.
type engineProvider struct {
	engine *gin.Engine
}

func (p *engineProvider) Get(ctx context.Context, path string, query url.Values) (int, []byte, error) {
	if !strings.HasPrefix(path, "/api/v1/") || strings.HasPrefix(path, "/api/v1/ai") {
		return 0, nil, fmt.Errorf("path %q is not an allowed read-only state source", path)
	}

	target := path
	if len(query) > 0 {
		target += "?" + query.Encode()
	}

	req := httptest.NewRequest(http.MethodGet, target, nil).WithContext(ctx)
	req.RemoteAddr = "127.0.0.1:0"

	type result struct {
		code int
		body []byte
		err  error
	}
	done := make(chan result, 1)

	go func() {
		rec := httptest.NewRecorder()
		defer func() {
			if r := recover(); r != nil {
				done <- result{err: fmt.Errorf("state handler panicked: %v", r)}
			}
		}()
		p.engine.ServeHTTP(rec, req)
		done <- result{code: rec.Code, body: rec.Body.Bytes()}
	}()

	select {
	case r := <-done:
		return r.code, r.body, r.err
	case <-ctx.Done():
		return 0, nil, fmt.Errorf("state source did not respond in time: %w", ctx.Err())
	}
}
