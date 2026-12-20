package ai

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"strings"
	"time"
)

const (
	defaultBaseURL     = "https://api.anthropic.com"
	defaultMaxTokens   = 2048
	maxResponseBytes   = 8 << 20
	anthropicHTTPLimit = 90 * time.Second
)

// DefaultModel is what ASK AI uses when ANTHROPIC_MODEL is not set (runshore-default-model-v1).
// ADMIN > Anthropic Model overrides it; the change applies from the next question.
const DefaultModel = "claude-sonnet-5-5"

var (
	// ErrMissingAPIKey is returned when ANTHROPIC_API_KEY is not configured.
	ErrMissingAPIKey = errors.New("ANTHROPIC_API_KEY is not set")
	// ErrMissingModel is no longer returned: an empty ANTHROPIC_MODEL means DefaultModel.
	// Kept so code that checks for it still builds.
	ErrMissingModel = errors.New("ANTHROPIC_MODEL is not set")
)

// Client is a minimal Anthropic Messages API client.
type Client struct {
	apiKey    string
	model     string
	baseURL   string
	maxTokens int
	http      *http.Client
}

// NewClientFromEnv builds a client from the environment:
//
//	ANTHROPIC_API_KEY  (required)
//	ANTHROPIC_MODEL    (optional; empty = DefaultModel, claude-sonnet-5-5)
//	ANTHROPIC_BASE_URL (optional; defaults to https://api.anthropic.com)
func NewClientFromEnv() (*Client, error) {
	apiKey := setting("ANTHROPIC_API_KEY")
	if apiKey == "" {
		return nil, ErrMissingAPIKey
	}

	model := setting("ANTHROPIC_MODEL")
	if model == "" {
		model = DefaultModel
	}

	baseURL := strings.TrimRight(setting("ANTHROPIC_BASE_URL"), "/")
	if baseURL == "" {
		baseURL = defaultBaseURL
	}

	return &Client{
		apiKey:    apiKey,
		model:     model,
		baseURL:   baseURL,
		maxTokens: defaultMaxTokens,
		http:      &http.Client{Timeout: anthropicHTTPLimit},
	}, nil
}

// Model returns the configured model identifier.
func (c *Client) Model() string { return c.model }

// CreateMessage calls POST /v1/messages. It never fabricates a response: any
// transport or API failure is returned as an error.
func (c *Client) CreateMessage(ctx context.Context, req MessagesRequest) (*MessagesResponse, error) {
	req.Model = c.model
	if req.MaxTokens == 0 {
		req.MaxTokens = c.maxTokens
	}

	body, err := json.Marshal(req)
	if err != nil {
		return nil, fmt.Errorf("encode Anthropic request: %w", err)
	}

	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, c.baseURL+"/v1/messages", bytes.NewReader(body))
	if err != nil {
		return nil, fmt.Errorf("build Anthropic request: %w", err)
	}
	httpReq.Header.Set("content-type", "application/json")
	httpReq.Header.Set("x-api-key", c.apiKey)
	httpReq.Header.Set("anthropic-version", anthropicVersion)

	resp, err := c.http.Do(httpReq)
	if err != nil {
		return nil, fmt.Errorf("Anthropic request failed: %w", err)
	}
	defer resp.Body.Close()

	raw, err := io.ReadAll(io.LimitReader(resp.Body, maxResponseBytes))
	if err != nil {
		return nil, fmt.Errorf("read Anthropic response: %w", err)
	}

	if resp.StatusCode != http.StatusOK {
		var apiErr apiErrorResponse
		if json.Unmarshal(raw, &apiErr) == nil && apiErr.Error.Message != "" {
			return nil, fmt.Errorf("Anthropic API error (HTTP %d, %s): %s",
				resp.StatusCode, apiErr.Error.Type, apiErr.Error.Message)
		}
		return nil, fmt.Errorf("Anthropic API error: HTTP %d", resp.StatusCode)
	}

	var out MessagesResponse
	if err := json.Unmarshal(raw, &out); err != nil {
		return nil, fmt.Errorf("decode Anthropic response: %w", err)
	}
	// Opt-in diagnostics deliberately record metadata only. Never log request
	// bodies, prompts, response text, thinking blocks, or credential values.
	if os.Getenv("RUNSHORE_AI_DIAGNOSTICS") == "1" {
		blockTypes := make([]string, 0, len(out.Content))
		for _, block := range out.Content {
			switch block.Type {
			case "text", "tool_use", "tool_result", "thinking", "redacted_thinking", "server_tool_use", "web_search_tool_result":
				blockTypes = append(blockTypes, block.Type)
			default:
				blockTypes = append(blockTypes, "other")
			}
		}
		log.Printf("[ASK_AI_DIAGNOSTICS] Anthropic response metadata: model=%q stop_reason=%q content_blocks=%d block_types=%q input_tokens=%d output_tokens=%d request_id=%q",
			out.Model, out.StopReason, len(out.Content), blockTypes,
			out.Usage.InputTokens, out.Usage.OutputTokens, resp.Header.Get("request-id"))
	}
	return &out, nil
}
