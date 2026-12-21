package ai

import "encoding/json"

// anthropicVersion is the Messages API version header value.
const anthropicVersion = "2023-06-01"

// ---------------------------------------------------------------------------
// Anthropic Messages API wire types (structured content blocks).
// ---------------------------------------------------------------------------

// ContentBlock is one structured content block. The fields used depend on Type:
//
//	"text":        Text
//	"tool_use":    ID, Name, Input           (produced by the model)
//	"tool_result": ToolUseID, Content, IsError (produced by this backend)
type ContentBlock struct {
	Type      string          `json:"type"`
	Text      string          `json:"text,omitempty"`
	ID        string          `json:"id,omitempty"`
	Name      string          `json:"name,omitempty"`
	Input     json.RawMessage `json:"input,omitempty"`
	ToolUseID string          `json:"tool_use_id,omitempty"`
	Content   string          `json:"content,omitempty"`
	IsError   bool            `json:"is_error,omitempty"`
	// Citations on text blocks (web search sources).
	Citations []Citation `json:"citations,omitempty"`

	// raw holds the exact JSON of a block received from the API. Assistant
	// turns must be sent back unmodified: block types this struct does not
	// model (for example "thinking" with its "thinking" text and
	// "signature", or "redacted_thinking") would otherwise lose required
	// fields and be rejected with HTTP 400.
	raw json.RawMessage
}

// UnmarshalJSON keeps a verbatim copy of the block alongside the parsed fields.
func (b *ContentBlock) UnmarshalJSON(data []byte) error {
	type plain ContentBlock
	// "content" is a string on tool_result blocks but a list on server tool
	// results (e.g. web_search_tool_result): accept both. The verbatim JSON
	// is kept in raw, so the block is still re-sent unchanged.
	var p struct {
		plain
		Content json.RawMessage `json:"content,omitempty"`
	}
	if err := json.Unmarshal(data, &p); err != nil {
		return err
	}
	*b = ContentBlock(p.plain)
	b.Content = ""
	if len(p.Content) > 0 && p.Content[0] == '"' {
		_ = json.Unmarshal(p.Content, &b.Content)
	}
	b.raw = append(json.RawMessage(nil), data...)
	return nil
}

// MarshalJSON re-emits API-received blocks verbatim; blocks built by this
// backend (text, tool_result) are encoded from their fields.
func (b ContentBlock) MarshalJSON() ([]byte, error) {
	if len(b.raw) > 0 {
		return b.raw, nil
	}
	type plain ContentBlock
	return json.Marshal(plain(b))
}

// Message is one conversation turn. Content is always a list of blocks so
// tool_use and tool_result can be carried alongside text.
type Message struct {
	Role    string         `json:"role"`
	Content []ContentBlock `json:"content"`
}

// ToolDefinition describes a tool offered to the model.
type ToolDefinition struct {
	// Type is set only for Anthropic server tools (e.g. web search).
	Type             string         `json:"type,omitempty"`
	Name             string         `json:"name"`
	Description      string         `json:"description,omitempty"`
	InputSchema      map[string]any `json:"input_schema,omitempty"`
	MaxUses          int            `json:"max_uses,omitempty"`
	AllowedDomains   []string       `json:"allowed_domains,omitempty"`
	Citations        *ToolCitations `json:"citations,omitempty"`
	MaxContentTokens int            `json:"max_content_tokens,omitempty"`
}

// MessagesRequest is the POST /v1/messages request body.
type MessagesRequest struct {
	Model     string           `json:"model"`
	MaxTokens int              `json:"max_tokens"`
	System    string           `json:"system,omitempty"`
	Messages  []Message        `json:"messages"`
	Tools     []ToolDefinition `json:"tools,omitempty"`
}

// Usage reports token consumption for one API call.
type Usage struct {
	InputTokens  int `json:"input_tokens"`
	OutputTokens int `json:"output_tokens"`
}

// MessagesResponse is the POST /v1/messages response body.
type MessagesResponse struct {
	ID         string         `json:"id"`
	Type       string         `json:"type"`
	Role       string         `json:"role"`
	Model      string         `json:"model"`
	Content    []ContentBlock `json:"content"`
	StopReason string         `json:"stop_reason"`
	Usage      Usage          `json:"usage"`
}

// apiErrorResponse is the Anthropic error envelope.
type apiErrorResponse struct {
	Type  string `json:"type"`
	Error struct {
		Type    string `json:"type"`
		Message string `json:"message"`
	} `json:"error"`
}

// ---------------------------------------------------------------------------
// Platform chat API types (POST /api/v1/ai/chat).
// ---------------------------------------------------------------------------

// ChatTurn is a prior plain-text turn supplied by the frontend.
type ChatTurn struct {
	Role    string `json:"role"`
	Content string `json:"content"`
}

// ChatRequest is the chat endpoint request body.
type ChatRequest struct {
	Message string     `json:"message"`
	History []ChatTurn `json:"history,omitempty"`
	// Scope is the execution scope currently selected in the UI. It is the
	// user's selection, not verified runtime state.
	Scope string `json:"scope,omitempty"`
	// Database is the selected database platform from the UI, not verified runtime state.
	Database string `json:"database,omitempty"`
	// Learn is set by the LEARN tab: tutor mode for one lesson (teaching.go).
	Learn *LearnContext `json:"learn,omitempty"`
}

// ToolTrace records one tool call made while answering, so the UI can show
// exactly which authoritative sources the answer was grounded in.
type ToolTrace struct {
	Tool      string `json:"tool"`
	Input     string `json:"input"`
	Source    string `json:"source,omitempty"`
	Available bool   `json:"available"`
	Error     string `json:"error,omitempty"`
	// Retrieval metadata, set only for search_runbooks.
	RetrievalMode           string `json:"retrieval_mode,omitempty"`
	RetrievalStatus         string `json:"retrieval_status,omitempty"`
	RetrievalFallbackReason string `json:"retrieval_fallback_reason,omitempty"`
}

// ProposedAction is PROPOSAL ONLY. The AI never executes infrastructure
// operations; the frontend is responsible for user approval and for invoking
// the deterministic REST endpoint. No proposal tools are offered to the model
// in this read-only phase, so this list is always empty for now.
type ProposedAction struct {
	Action      string `json:"action"`
	Target      string `json:"target,omitempty"`
	Description string `json:"description,omitempty"`
}

// ChatResponse is the chat endpoint response body.
type ChatResponse struct {
	Reply           string           `json:"reply"`
	Model           string           `json:"model,omitempty"`
	Scope           string           `json:"scope,omitempty"`
	ToolCalls       []ToolTrace      `json:"tool_calls"`
	ProposedActions []ProposedAction `json:"proposed_actions"`
	Iterations      int              `json:"iterations"`
	// Truncated is true when the tool-loop limit was reached before the model
	// produced a final answer.
	Truncated bool `json:"truncated,omitempty"`
	// Citations are the web sources the answer relied on (shown by the UI).
	Citations []Citation `json:"citations,omitempty"`
	// KnowledgeSources are the passages of the shipped knowledge base that search_runbooks
	// returned for this answer, with file, heading and line range. Cited is true when the
	// answer names the file.
	KnowledgeSources []KnowledgeSource `json:"knowledge_sources,omitempty"`
	// EvidenceStrength is "weak" when every knowledge search for this answer found only
	// a poor keyword match (the documents may not cover the question); empty otherwise.
	EvidenceStrength string `json:"evidence_strength,omitempty"`
	// UnverifiedSources are file paths the answer names that were not retrieved this turn.
	UnverifiedSources []string `json:"unverified_sources,omitempty"`
	// WebSearch is "on", "off" or "unavailable" for this answer.
	WebSearch string `json:"web_search,omitempty"`
}
