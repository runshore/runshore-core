package ai

// embed_tei.go - RunShore RAG M2 (ADR-003), step 2.4: client for the
// Text Embeddings Inference (TEI) service in K3s
// (platform/ai/embeddings/kubernetes/tei-embeddings.yaml).
//
// The index builder and rag_runtime.go use this client. At query time the
// runtime uses RAG_QUERY_EMBED_URL, then RAG_EMBED_URL, then the local TEI
// endpoint at 127.0.0.1:18080. Standard library only.
//
// What it does:
//   - connectTEIEmbedder calls GET /info once and refuses a server that serves a
//     different model. The model ID recorded in the index is "<model>@<revision>",
//     so a new model revision makes the index builder re-embed everything.
//   - Embed sends POST /embed with normalize=true and truncate=true, in batches no
//     bigger than the server's max_client_batch_size, and checks every reply: one
//     vector per text, the expected size, no NaN/Inf.
//   - Every request has a timeout and a capped response size. Lexical fallback
//     is selected by rag_runtime.go when this service is unavailable. Retry and
//     circuit-breaker policy remain separate runtime hardening work.

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const (
	teiDefaultModel = "BAAI/bge-small-en-v1.5"
	teiDefaultDims  = 384
	// teiMaxResponseBytes caps a reply: 32 vectors x 384 floats as JSON is well under 1 MiB.
	teiMaxResponseBytes = 16 << 20
)

// teiInfo is the part of TEI's GET /info reply the client uses.
type teiInfo struct {
	ModelID            string `json:"model_id"`
	ModelSHA           string `json:"model_sha"`
	MaxClientBatchSize int    `json:"max_client_batch_size"`
	MaxInputLength     int    `json:"max_input_length"`
}

// teiEmbedder implements ragEmbedder against a TEI server.
type teiEmbedder struct {
	base  *url.URL
	http  *http.Client
	model string // "<model_id>@<model_sha>" as reported by the server
	dims  int
	batch int
	info  teiInfo
}

// connectTEIEmbedder checks the server (GET /info) and returns a client for it.
// baseURL is e.g. http://127.0.0.1:8080 (a kubectl port-forward) or
// http://tei-embeddings.runshore-ai.svc (inside the cluster).
func connectTEIEmbedder(baseURL, wantModel string, dims int, timeout time.Duration) (*teiEmbedder, error) {
	u, err := url.Parse(strings.TrimSpace(baseURL))
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return nil, fmt.Errorf("embedding URL %q: want http(s)://host[:port]", baseURL)
	}
	if u.User != nil || u.RawQuery != "" || u.Fragment != "" {
		return nil, fmt.Errorf("embedding URL %q: no credentials, query or fragment allowed", u.Redacted())
	}
	if dims <= 0 || timeout <= 0 {
		return nil, fmt.Errorf("bad settings: dims %d, timeout %s", dims, timeout)
	}
	e := &teiEmbedder{base: u, http: &http.Client{Timeout: timeout}, dims: dims}

	var info teiInfo
	if err := e.call(http.MethodGet, "/info", nil, &info); err != nil {
		return nil, fmt.Errorf("TEI /info: %w", err)
	}
	if info.ModelID != wantModel {
		return nil, fmt.Errorf("TEI serves model %q, want %q", info.ModelID, wantModel)
	}
	e.info = info
	e.model = info.ModelID
	if info.ModelSHA != "" {
		e.model += "@" + info.ModelSHA
	}
	e.batch = ragEmbedBatch
	if info.MaxClientBatchSize > 0 && info.MaxClientBatchSize < e.batch {
		e.batch = info.MaxClientBatchSize
	}
	return e, nil
}

func (e *teiEmbedder) Model() string { return e.model }
func (e *teiEmbedder) Dims() int     { return e.dims }

// Embed returns one vector per text, in order.
func (e *teiEmbedder) Embed(texts []string) ([][]float32, error) {
	out := make([][]float32, 0, len(texts))
	for start := 0; start < len(texts); start += e.batch {
		part := texts[start:min(start+e.batch, len(texts))]
		req := struct {
			Inputs    []string `json:"inputs"`
			Normalize bool     `json:"normalize"`
			Truncate  bool     `json:"truncate"`
		}{part, true, true}
		var vecs [][]float32
		if err := e.call(http.MethodPost, "/embed", req, &vecs); err != nil {
			return nil, fmt.Errorf("TEI /embed (%d texts): %w", len(part), err)
		}
		if len(vecs) != len(part) {
			return nil, fmt.Errorf("TEI /embed returned %d vectors for %d texts", len(vecs), len(part))
		}
		for i, v := range vecs {
			if err := checkRAGVector(v, e.dims); err != nil {
				return nil, fmt.Errorf("TEI /embed text %d: %w", start+i, err)
			}
		}
		out = append(out, vecs...)
	}
	return out, nil
}

// call does one request and decodes a 200 JSON reply into out. Any other
// status becomes an error carrying TEI's {"error": ...} message when present.
func (e *teiEmbedder) call(method, path string, body, out any) error {
	var rd io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return err
		}
		rd = bytes.NewReader(b)
	}
	u := e.base.JoinPath(path)
	req, err := http.NewRequest(method, u.String(), rd)
	if err != nil {
		return err
	}
	req.Header.Set("Accept", "application/json")
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := e.http.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, teiMaxResponseBytes+1))
	if err != nil {
		return err
	}
	if len(raw) > teiMaxResponseBytes {
		return fmt.Errorf("reply larger than %d bytes", teiMaxResponseBytes)
	}
	if resp.StatusCode != http.StatusOK {
		var te struct {
			Error     string `json:"error"`
			ErrorType string `json:"error_type"`
		}
		if json.Unmarshal(raw, &te) == nil && te.Error != "" {
			return fmt.Errorf("HTTP %d %s: %s", resp.StatusCode, te.ErrorType, te.Error)
		}
		return fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	if err := json.Unmarshal(raw, out); err != nil {
		return errors.New("reply is not the expected JSON: " + err.Error())
	}
	return nil
}
