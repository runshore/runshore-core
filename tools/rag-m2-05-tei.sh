#!/usr/bin/env bash
# rag-m2-05-tei.sh - RunShore RAG M2, step 2.4: TEI embedding service manifest + Go HTTP client.
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd, branch work/containerd-runtime.
# WHAT IT DOES:
#   1. Read-only checks: step 2.3 code present, the two files this step edits are exactly the
#      committed step 2.3 versions (else stop), no name clash, new paths not git-ignored.
#      Also checks (read-only, warning only) that the pinned TEI image tag and model revision exist.
#   2. Adds platform/ai/embeddings/kubernetes/tei-embeddings.yaml (TEI CPU 1.9.4 + bge-small-en-v1.5
#      pinned revision, replicas 0, memory 512Mi request / 768Mi limit), ui/backend/ai/embed_tei.go
#      (stdlib HTTP client) and embed_tei_test.go (fake TEI server + manifest checks).
#      Edits ui/backend/ai/index_test.go and tools/rag-index-build.sh: RAG_EMBED_URL selects TEI.
#      NOTHING is deployed to K3s and Ask AI behaviour does not change. Step 2.5 deploys and measures.
#   3. Runs gofmt, go vet, go test ./ai/, go build and the full go test ./... . Any failure:
#      every file is restored from backup (or removed) and nothing is committed.
#   4. Regression gate: the fake-embedder index build still works and a rebuild changes nothing.
#   5. Writes docs/ai/retrieval/m2-tei-service.md and commits the 7 files (local, no push).
# Every command is printed with "$ " before it runs. No secrets are read or printed.
set -u -o pipefail
REPO="${REPO:-$HOME/runshore-v2-containerd}"
BACKEND="$REPO/ui/backend"
AIDIR="$BACKEND/ai"
MANIFEST_REL="platform/ai/embeddings/kubernetes/tei-embeddings.yaml"
DOC_REL="docs/ai/retrieval/m2-tei-service.md"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/m2-05-tei.log"
TS="$(date +%Y%m%d-%H%M%S)"
BK="$LOGDIR/backups/$TS"
SELF_DEST="$REPO/tools/rag-m2-05-tei.sh"
TOOL="$REPO/tools/rag-index-build.sh"
AUTHOR_NAME="RunShore"
AUTHOR_EMAIL="linick@runshore.co.uk"
TEI_IMAGE_TAG="cpu-1.9.4"
MODEL_ID="BAAI/bge-small-en-v1.5"
MODEL_REV="5c38ec7c405ec4b44b94cc5a9bb96e735b38267a"
# Exact step 2.3 versions of the two files this step replaces (and the new versions, for reruns).
OLD_INDEX_TEST_SHA="1917fceaf491168eb74e6dd8a017e80091c2e00d01f5acd2abdf2c7922c453db"
OLD_TOOL_SHA="00fc2e3152fd58238d4f9c783621ccc629c689c573482e35220316b834b54600"
say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }
g()   { git -C "$REPO" "$@"; }
field() { printf '%s\n' "$2" | sed -n "s/.* $1=\([^ ]*\).*/\1/p"; }
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }

echo "RunShore RAG M2 - step 2.4: TEI embedding service manifest + Go HTTP client"
echo "Run on: Mac. Repo: $REPO"
echo "Adds:   $MANIFEST_REL, ui/backend/ai/embed_tei.go, ui/backend/ai/embed_tei_test.go, $DOC_REL"
echo "Edits:  ui/backend/ai/index_test.go, tools/rag-index-build.sh (RAG_EMBED_URL selects TEI)"
echo "Deploys nothing to K3s (that is step 2.5). Ask AI behaviour: unchanged."
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
BRANCH="$(g rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" = "work/containerd-runtime" ] || { echo "ERROR: on branch '$BRANCH', expected work/containerd-runtime. Nothing done."; exit 1; }
command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on PATH. Nothing done."; exit 1; }
printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
read -r ans
[ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }
mkdir -p "$LOGDIR" "$BK" "$REPO/tools" "$REPO/docs/ai/retrieval" "$REPO/$(dirname "$MANIFEST_REL")"
exec > >(tee "$LOG") 2>&1
SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then
  cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"
fi
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
finish_clip() { command -v pbcopy >/dev/null 2>&1 && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard - paste it into the chat.)"; }; }
stop() { echo "ERROR: $*"; echo "Nothing changed."; finish_clip; exit 1; }

say "Write the new versions to a temp folder (nothing in the repo yet)"
cat > "$STAGE/tei-embeddings.yaml" <<'FILEEOF'
# tei-embeddings.yaml - RunShore RAG M2 (ADR-003), step 2.4: the embedding service.
#
# Hugging Face Text Embeddings Inference (TEI, Apache-2.0) serving BAAI/bge-small-en-v1.5
# (MIT, 384 dimensions) on CPU in the local K3s cluster (Lima on the Mac, WSL on the laptop).
#
# Pinned on purpose: the image tag and the model revision. A different model revision gives
# different vectors, and the index builder re-embeds everything when the model ID changes.
#
# replicas: 0 - the DEMO decision: the pod starts on first use, and lexical search is the
# always-available fallback. Start it by hand with:
#   kubectl --context k3s -n runshore-ai scale deployment/tei-embeddings --replicas=1
# Step 2.5 measures real memory on both hosts and confirms the 512Mi / 768Mi sizing.
#
# The model (about 130 MB) is cached on a small volume, so a restart does not download it again.
# No credentials are needed or stored here: the model is public (no Hugging Face login).
apiVersion: v1
kind: Namespace
metadata:
  name: runshore-ai
  labels:
    app.kubernetes.io/part-of: runshore
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: tei-model-cache
  namespace: runshore-ai
  labels:
    app.kubernetes.io/name: tei-embeddings
    app.kubernetes.io/part-of: runshore
spec:
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 1Gi
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: tei-embeddings
  namespace: runshore-ai
  labels:
    app.kubernetes.io/name: tei-embeddings
    app.kubernetes.io/part-of: runshore
spec:
  replicas: 0
  strategy:
    type: Recreate # one pod owns the ReadWriteOnce cache volume
  selector:
    matchLabels:
      app.kubernetes.io/name: tei-embeddings
  template:
    metadata:
      labels:
        app.kubernetes.io/name: tei-embeddings
        app.kubernetes.io/part-of: runshore
    spec:
      automountServiceAccountToken: false
      securityContext:
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: tei
          image: ghcr.io/huggingface/text-embeddings-inference:cpu-1.9.4
          imagePullPolicy: IfNotPresent
          args:
            - --model-id
            - BAAI/bge-small-en-v1.5
            - --revision
            - 5c38ec7c405ec4b44b94cc5a9bb96e735b38267a
            - --port
            - "8080"
            - --max-client-batch-size
            - "32"
          env:
            - name: HUGGINGFACE_HUB_CACHE
              value: /data
          ports:
            - name: http
              containerPort: 8080
          resources:
            requests:
              cpu: 250m
              memory: 512Mi
            limits:
              cpu: "2"
              memory: 768Mi
          securityContext:
            allowPrivilegeEscalation: false
            capabilities:
              drop:
                - ALL
          volumeMounts:
            - name: model-cache
              mountPath: /data
          startupProbe: # first start downloads the model: allow up to 5 minutes
            httpGet:
              path: /health
              port: http
            periodSeconds: 5
            failureThreshold: 60
          readinessProbe:
            httpGet:
              path: /health
              port: http
            periodSeconds: 10
            timeoutSeconds: 3
          livenessProbe:
            httpGet:
              path: /health
              port: http
            periodSeconds: 20
            timeoutSeconds: 5
            failureThreshold: 3
      volumes:
        - name: model-cache
          persistentVolumeClaim:
            claimName: tei-model-cache
---
apiVersion: v1
kind: Service
metadata:
  name: tei-embeddings
  namespace: runshore-ai
  labels:
    app.kubernetes.io/name: tei-embeddings
    app.kubernetes.io/part-of: runshore
spec:
  type: ClusterIP
  selector:
    app.kubernetes.io/name: tei-embeddings
  ports:
    - name: http
      port: 80
      targetPort: http
FILEEOF
cat > "$STAGE/embed_tei.go" <<'FILEEOF'
package ai

// embed_tei.go - RunShore RAG M2 (ADR-003), step 2.4: client for the
// Text Embeddings Inference (TEI) service in K3s
// (platform/ai/embeddings/kubernetes/tei-embeddings.yaml).
//
// This file is NOT used by Ask AI yet. Only the index builder uses it, and only
// when RAG_EMBED_URL is set (tools/rag-index-build.sh); otherwise the builder
// keeps the offline fake embedder. Standard library only.
//
// What it does:
//   - connectTEIEmbedder calls GET /info once and refuses a server that serves a
//     different model. The model ID recorded in the index is "<model>@<revision>",
//     so a new model revision makes the index builder re-embed everything.
//   - Embed sends POST /embed with normalize=true and truncate=true, in batches no
//     bigger than the server's max_client_batch_size, and checks every reply: one
//     vector per text, the expected size, no NaN/Inf.
//   - Every request has a timeout and a capped response size. Retries, the
//     circuit breaker and the lexical fallback belong to M3, not here.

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
FILEEOF
cat > "$STAGE/embed_tei_test.go" <<'FILEEOF'
package ai

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"gopkg.in/yaml.v3"
)

// embed_tei_test.go - RunShore RAG M2 step 2.4: tests for embed_tei.go against
// a fake TEI server, and checks of the K3s manifest. No network, no cluster.

const testTEISHA = "5c38ec7c405ec4b44b94cc5a9bb96e735b38267a"

// fakeTEI mimics TEI's /info and /embed. mode changes /embed's reply.
type fakeTEI struct {
	mu       sync.Mutex
	model    string
	maxBatch int
	dims     int
	mode     string // "", "count", "dims", "422", "500", "slow", "garbage"
	batches  []int
	lastBody map[string]any
}

func (f *fakeTEI) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	switch {
	case r.Method == http.MethodGet && r.URL.Path == "/info":
		json.NewEncoder(w).Encode(map[string]any{
			"model_id": f.model, "model_sha": testTEISHA, "model_dtype": "float32",
			"max_client_batch_size": f.maxBatch, "max_input_length": 512,
		})
	case r.Method == http.MethodPost && r.URL.Path == "/embed":
		var body map[string]any
		raw, _ := io.ReadAll(r.Body)
		if err := json.Unmarshal(raw, &body); err != nil {
			http.Error(w, "bad json", http.StatusBadRequest)
			return
		}
		inputs, _ := body["inputs"].([]any)
		f.mu.Lock()
		f.batches = append(f.batches, len(inputs))
		f.lastBody = body
		mode := f.mode
		f.mu.Unlock()
		if len(inputs) > f.maxBatch {
			w.WriteHeader(http.StatusUnprocessableEntity)
			io.WriteString(w, `{"error":"batch size too large","error_type":"Validation"}`)
			return
		}
		switch mode {
		case "422":
			w.WriteHeader(http.StatusUnprocessableEntity)
			io.WriteString(w, `{"error":"input is empty","error_type":"Validation"}`)
			return
		case "500":
			w.WriteHeader(http.StatusInternalServerError)
			return
		case "slow":
			time.Sleep(300 * time.Millisecond)
		case "garbage":
			io.WriteString(w, `{"not":"a list"}`)
			return
		}
		f2 := &fakeEmbedder{dims: f.dims}
		texts := make([]string, len(inputs))
		for i, in := range inputs {
			texts[i], _ = in.(string)
		}
		vecs, _ := f2.Embed(texts)
		switch mode {
		case "count":
			vecs = vecs[:len(vecs)-1]
		case "dims":
			vecs[0] = vecs[0][:3]
		}
		json.NewEncoder(w).Encode(vecs)
	default:
		http.NotFound(w, r)
	}
}

func newFakeTEI(t *testing.T, maxBatch int) (*fakeTEI, *httptest.Server) {
	t.Helper()
	f := &fakeTEI{model: teiDefaultModel, maxBatch: maxBatch, dims: teiDefaultDims}
	srv := httptest.NewServer(f)
	t.Cleanup(srv.Close)
	return f, srv
}

func sampleTexts(n int) []string {
	out := make([]string, n)
	for i := range out {
		out[i] = strings.Repeat("text ", i+1)
	}
	return out
}

func TestTEIConnectChecksModelAndRecordsRevision(t *testing.T) {
	_, srv := newFakeTEI(t, 32)
	e, err := connectTEIEmbedder(srv.URL, teiDefaultModel, teiDefaultDims, 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	if e.Model() != teiDefaultModel+"@"+testTEISHA || e.Dims() != 384 || e.batch != 32 {
		t.Fatalf("model %q dims %d batch %d", e.Model(), e.Dims(), e.batch)
	}
	if _, err := connectTEIEmbedder(srv.URL, "other/model", 384, time.Second); err == nil || !strings.Contains(err.Error(), "other/model") {
		t.Fatalf("wrong model: want an error naming it, got %v", err)
	}
	for _, bad := range []string{"", "ftp://h", "http://", "http://user:pw@h:1", "http://h:1/?x=1", "::"} {
		if _, err := connectTEIEmbedder(bad, teiDefaultModel, 384, time.Second); err == nil {
			t.Fatalf("URL %q: want an error", bad)
		}
		if err != nil && strings.Contains(bad, "pw") && strings.Contains(err.Error(), "pw") {
			t.Fatal("error message leaked the URL password")
		}
	}
	if _, err := connectTEIEmbedder("http://127.0.0.1:1", teiDefaultModel, 384, time.Second); err == nil {
		t.Fatal("nothing listening: want an error")
	}
}

func TestTEIEmbedBatchesToServerLimitAndKeepsOrder(t *testing.T) {
	f, srv := newFakeTEI(t, 8)
	e, err := connectTEIEmbedder(srv.URL, teiDefaultModel, teiDefaultDims, 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	in := sampleTexts(20)
	vecs, err := e.Embed(in)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(f.batches, []int{8, 8, 4}) {
		t.Fatalf("batches %v, want [8 8 4]", f.batches)
	}
	want, _ := (&fakeEmbedder{dims: 384}).Embed(in)
	for i := range in {
		if len(vecs[i]) != 384 || vecs[i][0] != want[i][0] || vecs[i][383] != want[i][383] {
			t.Fatalf("vector %d out of order or wrong", i)
		}
	}
	if f.lastBody["normalize"] != true || f.lastBody["truncate"] != true {
		t.Fatalf("request body %v: want normalize and truncate true", f.lastBody)
	}
}

func TestTEIEmbedRejectsBadReplies(t *testing.T) {
	for _, mode := range []string{"count", "dims", "422", "500", "garbage", "slow"} {
		f, srv := newFakeTEI(t, 32)
		e, err := connectTEIEmbedder(srv.URL, teiDefaultModel, teiDefaultDims, 150*time.Millisecond)
		if err != nil {
			t.Fatal(err)
		}
		f.mode = mode
		_, err = e.Embed(sampleTexts(3))
		if err == nil {
			t.Fatalf("mode %s: want an error", mode)
		}
		if mode == "422" && !strings.Contains(err.Error(), "input is empty") {
			t.Fatalf("422: want TEI's message in the error, got %v", err)
		}
		var ne interface{ Timeout() bool }
		if mode == "slow" && !(errors.As(err, &ne) && ne.Timeout()) {
			t.Fatalf("slow: want a timeout error, got %v", err)
		}
	}
}

// TestTEIBuildsIndexThroughClient runs the real index builder through the TEI
// client: same result as the fake embedder, and a second build embeds nothing.
func TestTEIBuildsIndexThroughClient(t *testing.T) {
	f, srv := newFakeTEI(t, 32)
	e, err := connectTEIEmbedder(srv.URL, teiDefaultModel, teiDefaultDims, 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	s, order := sampleSections()
	chunks := chunkFile("docs/guide.md", sampleDoc(s, order))
	idx, st, err := buildRAGIndex(chunks, nil, e)
	if err != nil || st.Embedded != len(chunks) || idx.Model != teiDefaultModel+"@"+testTEISHA {
		t.Fatalf("build: %+v model %q err %v", st, idx.Model, err)
	}
	calls := len(f.batches)
	_, st, err = buildRAGIndex(chunks, idx, e)
	if err != nil || st.Embedded != 0 || len(f.batches) != calls {
		t.Fatalf("rebuild: %+v err %v, extra calls %d", st, err, len(f.batches)-calls)
	}
}

// TestTEIManifest checks the K3s manifest for the properties the design relies
// on, so an edit cannot quietly drop them.
func TestTEIManifest(t *testing.T) {
	p := filepath.Join("..", "..", "..", "platform", "ai", "embeddings", "kubernetes", "tei-embeddings.yaml")
	data, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	type container struct {
		Image     string   `yaml:"image"`
		Args      []string `yaml:"args"`
		Resources struct {
			Requests map[string]string `yaml:"requests"`
			Limits   map[string]string `yaml:"limits"`
		} `yaml:"resources"`
		StartupProbe   map[string]any `yaml:"startupProbe"`
		ReadinessProbe map[string]any `yaml:"readinessProbe"`
		LivenessProbe  map[string]any `yaml:"livenessProbe"`
		SecurityCtx    struct {
			AllowPrivilegeEscalation *bool `yaml:"allowPrivilegeEscalation"`
		} `yaml:"securityContext"`
	}
	type doc struct {
		Kind     string `yaml:"kind"`
		Metadata struct {
			Name      string `yaml:"name"`
			Namespace string `yaml:"namespace"`
		} `yaml:"metadata"`
		Spec struct {
			Replicas *int `yaml:"replicas"`
			Template struct {
				Spec struct {
					AutomountSAToken *bool       `yaml:"automountServiceAccountToken"`
					Containers       []container `yaml:"containers"`
				} `yaml:"spec"`
			} `yaml:"template"`
		} `yaml:"spec"`
	}
	dec := yaml.NewDecoder(strings.NewReader(string(data)))
	kinds := map[string]doc{}
	for {
		var d doc
		if err := dec.Decode(&d); err == io.EOF {
			break
		} else if err != nil {
			t.Fatalf("parse: %v", err)
		}
		if d.Kind != "Namespace" && d.Metadata.Namespace != "runshore-ai" {
			t.Fatalf("%s %s: namespace %q, want runshore-ai", d.Kind, d.Metadata.Name, d.Metadata.Namespace)
		}
		kinds[d.Kind] = d
	}
	for _, k := range []string{"Namespace", "PersistentVolumeClaim", "Deployment", "Service"} {
		if _, ok := kinds[k]; !ok {
			t.Fatalf("missing %s", k)
		}
	}
	dep := kinds["Deployment"]
	if dep.Spec.Replicas == nil || *dep.Spec.Replicas != 0 {
		t.Fatal("Deployment must start with replicas: 0 (starts on first use)")
	}
	if a := dep.Spec.Template.Spec.AutomountSAToken; a == nil || *a {
		t.Fatal("automountServiceAccountToken must be false")
	}
	cs := dep.Spec.Template.Spec.Containers
	if len(cs) != 1 {
		t.Fatalf("want 1 container, got %d", len(cs))
	}
	c := cs[0]
	if !strings.HasPrefix(c.Image, "ghcr.io/huggingface/text-embeddings-inference:cpu-1.") || strings.HasSuffix(c.Image, "latest") {
		t.Fatalf("image %q: want a pinned TEI CPU tag", c.Image)
	}
	args := " " + strings.Join(c.Args, " ") + " "
	for _, want := range []string{" --model-id " + teiDefaultModel + " ", " --revision " + testTEISHA + " ", " --max-client-batch-size 32 "} {
		if !strings.Contains(args, want) {
			t.Fatalf("args %q missing %q", args, strings.TrimSpace(want))
		}
	}
	if c.Resources.Requests["memory"] != "512Mi" || c.Resources.Limits["memory"] != "768Mi" || c.Resources.Limits["cpu"] == "" {
		t.Fatalf("resources %+v: want memory 512Mi/768Mi and a CPU limit", c.Resources)
	}
	if c.StartupProbe == nil || c.ReadinessProbe == nil || c.LivenessProbe == nil {
		t.Fatal("want startup, readiness and liveness probes")
	}
	if c.SecurityCtx.AllowPrivilegeEscalation == nil || *c.SecurityCtx.AllowPrivilegeEscalation {
		t.Fatal("allowPrivilegeEscalation must be false")
	}
}
FILEEOF
cat > "$STAGE/index_test.go" <<'FILEEOF'
package ai

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

// index_test.go - RunShore RAG M2 step 2.3: tests for index.go, plus
// TestRAGIndexBuild, which tools/rag-index-build.sh runs to build the index
// file with the fake embedder. Nothing here touches Ask AI behaviour.

// fakeEmbedder is deterministic and offline: each vector is derived from
// SHA-256 of the text, so the same text always gives the same vector. The
// vectors carry no meaning (similar texts are NOT close); the fake exists to
// test the index format and incremental rebuilds before the real model
// (step 2.4). It lives only in tests, so it can never ship in the binary.
type fakeEmbedder struct {
	dims  int
	calls int // Embed calls
	texts int // texts embedded
}

func (f *fakeEmbedder) Model() string { return fmt.Sprintf("fake-sha256-%d", f.dims) }
func (f *fakeEmbedder) Dims() int     { return f.dims }

func (f *fakeEmbedder) Embed(texts []string) ([][]float32, error) {
	f.calls++
	f.texts += len(texts)
	out := make([][]float32, len(texts))
	for i, t := range texts {
		v := make([]float32, f.dims)
		for block := 0; block*8 < f.dims; block++ {
			h := sha256.Sum256([]byte(fmt.Sprintf("%d\x00%s", block, t)))
			for k := 0; k < 8 && block*8+k < f.dims; k++ {
				u := binary.LittleEndian.Uint32(h[4*k:])
				v[block*8+k] = float32(float64(u)/math.MaxUint32*2 - 1)
			}
		}
		n := vectorNorm(v)
		for j := range v {
			v[j] = float32(float64(v[j]) / n)
		}
		out[i] = v
	}
	return out, nil
}

// badEmbedder returns broken output to test the builder's checks.
type badEmbedder struct{ mode string }

func (b badEmbedder) Model() string { return "bad" }
func (b badEmbedder) Dims() int     { return 4 }
func (b badEmbedder) Embed(texts []string) ([][]float32, error) {
	switch b.mode {
	case "error":
		return nil, errors.New("service unavailable")
	case "count":
		return [][]float32{{1, 0, 0, 0}}, nil
	}
	out := make([][]float32, len(texts))
	for i := range out {
		if b.mode == "dims" {
			out[i] = []float32{1, 0}
		} else {
			out[i] = []float32{1, float32(math.NaN()), 0, 0}
		}
	}
	return out, nil
}

// sampleDoc is a small Markdown file with four sections that each become one
// chunk (each body is above chunkMinChars).
func sampleDoc(sections map[string]string, order []string) string {
	var b strings.Builder
	b.WriteString("# Guide\n\n")
	for _, name := range order {
		fmt.Fprintf(&b, "## %s\n\n%s\n\n", name, sections[name])
	}
	return b.String()
}

func sampleSections() (map[string]string, []string) {
	order := []string{"Install", "Configure", "Run", "Troubleshoot"}
	s := map[string]string{}
	for _, name := range order {
		s[name] = strings.Repeat(name+" step explained in enough words to stand alone. ", 6)
	}
	return s, order
}

func mustBuild(t *testing.T, chunks []knowledgeChunk, prev *ragIndex, emb ragEmbedder) (*ragIndex, ragBuildStats) {
	t.Helper()
	idx, st, err := buildRAGIndex(chunks, prev, emb)
	if err != nil {
		t.Fatalf("build: %v", err)
	}
	return idx, st
}

func TestRAGIndexFakeEmbedderIsDeterministicAndNormalised(t *testing.T) {
	f := &fakeEmbedder{dims: 384}
	a, _ := f.Embed([]string{"hello", "world"})
	b, _ := f.Embed([]string{"hello"})
	if !reflect.DeepEqual(a[0], b[0]) {
		t.Fatal("same text gave different vectors")
	}
	if reflect.DeepEqual(a[0], a[1]) {
		t.Fatal("different texts gave the same vector")
	}
	if len(a[0]) != 384 || math.Abs(vectorNorm(a[0])-1) > 1e-5 {
		t.Fatalf("len %d norm %f, want 384 and 1", len(a[0]), vectorNorm(a[0]))
	}
}

func TestRAGIndexSecondBuildReusesEverything(t *testing.T) {
	s, order := sampleSections()
	chunks := chunkFile("docs/guide.md", sampleDoc(s, order))
	if len(chunks) != 4 {
		t.Fatalf("want 4 chunks, got %d", len(chunks))
	}
	f := &fakeEmbedder{dims: 16}
	first, st := mustBuild(t, chunks, nil, f)
	if st.Embedded != 4 || st.Reused != 0 || st.FullRebuild {
		t.Fatalf("first build: %+v", st)
	}
	f2 := &fakeEmbedder{dims: 16}
	second, st := mustBuild(t, chunks, first, f2)
	if st.Embedded != 0 || st.Reused != 4 || st.Removed != 0 || f2.calls != 0 {
		t.Fatalf("second build: %+v, embed calls %d", st, f2.calls)
	}
	a, _ := encodeRAGIndex(first)
	b, _ := encodeRAGIndex(second)
	if !bytes.Equal(a, b) {
		t.Fatal("second build produced different bytes")
	}
}

func TestRAGIndexReembedsOnlyChangedChunks(t *testing.T) {
	s, order := sampleSections()
	prev, _ := mustBuild(t, chunkFile("docs/guide.md", sampleDoc(s, order)), nil, &fakeEmbedder{dims: 16})

	// Edit one section, drop one, add one.
	s["Run"] = strings.Repeat("Run it differently now, with new words in it. ", 6)
	s["Upgrade"] = strings.Repeat("Upgrade steps written out in full sentences. ", 6)
	order = []string{"Install", "Configure", "Run", "Upgrade"}
	f := &fakeEmbedder{dims: 16}
	next, st := mustBuild(t, chunkFile("docs/guide.md", sampleDoc(s, order)), prev, f)
	if st.Embedded != 2 || st.Reused != 2 || st.Removed != 1 || f.texts != 2 {
		t.Fatalf("want 2 embedded (Run, Upgrade), 2 reused, 1 removed; got %+v, texts %d", st, f.texts)
	}
	byID := map[string][]float32{}
	for _, e := range prev.Chunks {
		byID[e.ID] = e.Vector
	}
	for _, e := range next.Chunks {
		old, existed := byID[e.ID]
		changed := e.Heading == "Guide > Run" || e.Heading == "Guide > Upgrade"
		if !changed && !reflect.DeepEqual(old, e.Vector) {
			t.Fatalf("%s: unchanged chunk got a new vector", e.ID)
		}
		if changed && existed && reflect.DeepEqual(old, e.Vector) {
			t.Fatalf("%s: changed chunk kept its old vector", e.ID)
		}
	}
}

func TestRAGIndexModelChangeForcesFullRebuild(t *testing.T) {
	s, order := sampleSections()
	chunks := chunkFile("docs/guide.md", sampleDoc(s, order))
	prev, _ := mustBuild(t, chunks, nil, &fakeEmbedder{dims: 8})
	next, st := mustBuild(t, chunks, prev, &fakeEmbedder{dims: 16})
	if !st.FullRebuild || st.Embedded != 4 || st.Reused != 0 || next.Dims != 16 {
		t.Fatalf("want full rebuild at 16 dims, got %+v dims %d", st, next.Dims)
	}
}

func TestRAGIndexRejectsBadEmbedderOutput(t *testing.T) {
	s, order := sampleSections()
	chunks := chunkFile("docs/guide.md", sampleDoc(s, order))
	for _, mode := range []string{"error", "count", "dims", "nan"} {
		if _, _, err := buildRAGIndex(chunks, nil, badEmbedder{mode: mode}); err == nil {
			t.Fatalf("mode %s: want an error", mode)
		}
	}
	dup := []knowledgeChunk{chunks[0], chunks[0]}
	if _, _, err := buildRAGIndex(dup, nil, &fakeEmbedder{dims: 4}); err == nil {
		t.Fatal("duplicate chunk IDs: want an error")
	}
}

func TestRAGIndexWriteLoadAndNoopWrite(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "sub", "knowledge-index.json")
	if idx, err := loadRAGIndex(p); idx != nil || err != nil {
		t.Fatalf("missing file: got %v, %v; want nil, nil", idx, err)
	}
	s, order := sampleSections()
	idx, _ := mustBuild(t, chunkFile("docs/guide.md", sampleDoc(s, order)), nil, &fakeEmbedder{dims: 16})
	changed, sum1, err := writeRAGIndex(p, idx)
	if err != nil || !changed {
		t.Fatalf("first write: changed=%v err=%v", changed, err)
	}
	info1, _ := os.Stat(p)
	time.Sleep(20 * time.Millisecond)
	changed, sum2, err := writeRAGIndex(p, idx)
	if err != nil || changed || sum1 != sum2 {
		t.Fatalf("second write: changed=%v err=%v sums %s %s", changed, err, sum1, sum2)
	}
	info2, _ := os.Stat(p)
	if !info1.ModTime().Equal(info2.ModTime()) {
		t.Fatal("no-op write touched the file")
	}
	got, err := loadRAGIndex(p)
	if err != nil || !reflect.DeepEqual(got, idx) {
		t.Fatalf("round trip: err=%v equal=%v", err, reflect.DeepEqual(got, idx))
	}
	if left, _ := filepath.Glob(filepath.Join(dir, "sub", ".rag-index-*.tmp")); len(left) != 0 {
		t.Fatalf("temp files left behind: %v", left)
	}

	bad := map[string]string{
		"version": strings.Replace(string(mustEncode(t, idx)), `"version":1`, `"version":99`, 1),
		"dims":    strings.Replace(string(mustEncode(t, idx)), `"dims":16`, `"dims":15`, 1),
		"json":    "{not json",
	}
	for name, content := range bad {
		bp := filepath.Join(dir, name+".json")
		if err := os.WriteFile(bp, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		if _, err := loadRAGIndex(bp); err == nil {
			t.Fatalf("%s: want a load error", name)
		}
	}
}

func mustEncode(t *testing.T, idx *ragIndex) []byte {
	t.Helper()
	b, err := encodeRAGIndex(idx)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestRAGIndexNearestFindsItself(t *testing.T) {
	s, order := sampleSections()
	idx, _ := mustBuild(t, chunkFile("docs/guide.md", sampleDoc(s, order)), nil, &fakeEmbedder{dims: 64})
	for i, e := range idx.Chunks {
		hits, err := idx.nearest(e.Vector, 2)
		if err != nil || len(hits) != 2 || hits[0].Index != i || math.Abs(hits[0].Score-1) > 1e-5 || hits[1].Score > hits[0].Score {
			t.Fatalf("chunk %d: hits %+v err %v", i, hits, err)
		}
	}
	if hits, _ := idx.nearest(idx.Chunks[0].Vector, 99); len(hits) != len(idx.Chunks) {
		t.Fatalf("k larger than index: got %d hits", len(hits))
	}
	if _, err := idx.nearest([]float32{1, 2}, 1); err == nil {
		t.Fatal("wrong query size: want an error")
	}
	if _, err := idx.nearest(make([]float32, 64), 1); err == nil {
		t.Fatal("zero query: want an error")
	}
}

// bundleChunks chunks every file in knowledge/manifest.txt, as the deployed
// index will.
func bundleChunks(t *testing.T) []knowledgeChunk {
	t.Helper()
	repoRoot := filepath.Clean(filepath.Join("..", "..", ".."))
	var chunks []knowledgeChunk
	for _, entry := range readManifest(t, repoRoot) {
		data, err := os.ReadFile(filepath.Join(repoRoot, filepath.FromSlash(entry)))
		if err != nil {
			continue // missing files are reported by the retrieval harness
		}
		chunks = append(chunks, chunkFile(entry, string(data))...)
	}
	return chunks
}

// TestRAGIndexKnowledgeBundleRebuildIsNoop is the step 2.3 gate inside the
// normal test suite: build the real bundle twice; the second build embeds
// nothing and writes nothing.
func TestRAGIndexKnowledgeBundleRebuildIsNoop(t *testing.T) {
	chunks := bundleChunks(t)
	if len(chunks) == 0 {
		t.Fatal("no chunks from the knowledge bundle")
	}
	p := filepath.Join(t.TempDir(), "knowledge-index.json")
	first, st := mustBuild(t, chunks, nil, &fakeEmbedder{dims: 384})
	if st.Embedded != len(chunks) {
		t.Fatalf("first build: %+v", st)
	}
	if changed, _, err := writeRAGIndex(p, first); err != nil || !changed {
		t.Fatalf("first write: changed=%v err=%v", changed, err)
	}
	prev, err := loadRAGIndex(p)
	if err != nil {
		t.Fatal(err)
	}
	f := &fakeEmbedder{dims: 384}
	second, st := mustBuild(t, chunks, prev, f)
	if st.Embedded != 0 || st.Reused != len(chunks) || f.calls != 0 {
		t.Fatalf("second build: %+v, embed calls %d", st, f.calls)
	}
	if changed, _, err := writeRAGIndex(p, second); err != nil || changed {
		t.Fatalf("second write: changed=%v err=%v", changed, err)
	}
}

// TestRAGIndexBuild builds the index file for tools/rag-index-build.sh. It is
// skipped unless RAG_INDEX_OUT names the output file. It prints one line that
// starts with RAG_INDEX_RESULT for the script to read.
func TestRAGIndexBuild(t *testing.T) {
	out := strings.TrimSpace(os.Getenv("RAG_INDEX_OUT"))
	if out == "" {
		t.Skip("set RAG_INDEX_OUT=<file> to build the index (tools/rag-index-build.sh)")
	}
	chunks := bundleChunks(t)
	prev, err := loadRAGIndex(out)
	if err != nil {
		t.Logf("previous index not usable (%v): building from scratch", err)
		prev = nil
	}
	// RAG_EMBED_URL set: the real model through TEI (step 2.4). Unset: the
	// offline fake embedder.
	var emb ragEmbedder = &fakeEmbedder{dims: 384}
	if u := strings.TrimSpace(os.Getenv("RAG_EMBED_URL")); u != "" {
		tei, err := connectTEIEmbedder(u, teiDefaultModel, teiDefaultDims, 120*time.Second)
		if err != nil {
			t.Fatalf("embedding service: %v", err)
		}
		emb = tei
	}
	started := time.Now()
	idx, st, err := buildRAGIndex(chunks, prev, emb)
	if err != nil {
		t.Fatalf("build: %v", err)
	}
	changed, sum, err := writeRAGIndex(out, idx)
	if err != nil {
		t.Fatalf("write %s: %v", out, err)
	}
	buildMs := time.Since(started).Milliseconds()
	info, err := os.Stat(out)
	if err != nil {
		t.Fatal(err)
	}
	q, err := emb.Embed([]string{chunks[0].EmbedText()})
	if err != nil {
		t.Fatalf("embed search query: %v", err)
	}
	searchStart := time.Now()
	hits, err := idx.nearest(q[0], 5)
	searchUs := time.Since(searchStart).Microseconds()
	if err != nil || len(hits) == 0 || idx.Chunks[hits[0].Index].ID != chunks[0].ID {
		t.Fatalf("search self-check failed: %+v %v", hits, err)
	}
	t.Logf("RAG_INDEX_RESULT model=%s dims=%d chunks=%d embedded=%d reused=%d removed=%d full_rebuild=%v written=%v bytes=%d sha256=%s build_ms=%d search_us=%d",
		idx.Model, idx.Dims, st.Chunks, st.Embedded, st.Reused, st.Removed, st.FullRebuild, changed, info.Size(), sum,
		buildMs, searchUs)
}
FILEEOF
cat > "$STAGE/rag-index-build.sh" <<'FILEEOF'
#!/usr/bin/env bash
# rag-index-build.sh - RunShore RAG: build the vector index of the Ask AI knowledge bundle.
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd (override with REPO=...).
# WHAT IT DOES:
#   1. Chunks every file listed in knowledge/manifest.txt (ui/backend/ai/chunk.go).
#   2. Loads the previous index if there is one and re-embeds ONLY chunks whose hash changed.
#   3. Writes rag/index/knowledge-index.json atomically, and only if its bytes changed.
#      rag/ is git-ignored: the index is a build output and is never committed.
#   Embedder: RAG_EMBED_URL unset -> fake-sha256-384 (deterministic, offline, vectors have NO meaning).
#             RAG_EMBED_URL set   -> BAAI/bge-small-en-v1.5 through the TEI service (step 2.4), e.g.
#             RAG_EMBED_URL=http://127.0.0.1:18080 with a kubectl port-forward to svc/tei-embeddings.
#   Switching embedder changes the model ID in the index, so every chunk is embedded again once.
# USAGE:  bash tools/rag-index-build.sh          (asks first, logs, copies output to clipboard)
#         bash tools/rag-index-build.sh --yes    (no prompt, no log, no clipboard: for other scripts)
# The last line printed starts with RAG_INDEX_RESULT (counts, bytes, sha256, timings).
set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
BACKEND="$REPO/ui/backend"
OUT="${RAG_INDEX_OUT:-$REPO/rag/index/knowledge-index.json}"
LOGDIR="$REPO/logs/rag"; LOG="$LOGDIR/index-build.log"
say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }
YES=0; [ "${1:-}" = "--yes" ] && YES=1

echo "RunShore RAG - build the knowledge index. Run on: Mac."
EMB_URL="${RAG_EMBED_URL:-}"
if [ -n "$EMB_URL" ]; then EMB_DESC="BAAI/bge-small-en-v1.5 via TEI at $EMB_URL"; else EMB_DESC="fake-sha256-384 (offline; set RAG_EMBED_URL for the real model)"; fi
echo "Output: $OUT (git-ignored, not committed)."
echo "Embedder: $EMB_DESC"
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on PATH. Nothing done."; exit 1; }
[ -f "$BACKEND/ai/index.go" ] || { echo "ERROR: ui/backend/ai/index.go missing (RAG M2 step 2.3 not applied). Nothing done."; exit 1; }
case "$OUT" in
  "$REPO"/*) git -C "$REPO" check-ignore -q "${OUT#"$REPO"/}" || { echo "ERROR: $OUT is inside the repo but NOT git-ignored. Nothing done."; exit 1; } ;;
esac
if [ "$YES" = 0 ]; then
  printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
  read -r ans; [ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }
  mkdir -p "$LOGDIR"
  exec > >(tee "$LOG") 2>&1
fi
TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT

say "Build (chunk, re-embed changed chunks only, write if changed)"
run "cd '$BACKEND' && RAG_EMBED_URL='$EMB_URL' RAG_INDEX_OUT='$OUT' go test -count=1 -v -timeout 20m -run '^TestRAGIndexBuild\$' ./ai/ > '$TMP' 2>&1"
RC=$?
sed -e 's/^ *//' "$TMP" | grep -v -E '^(=== RUN|PASS$|ok )' | grep -v 'RAG_INDEX_RESULT'
RESULT="$(grep -o 'RAG_INDEX_RESULT.*' "$TMP" | tail -1)"
if [ "$RC" -ne 0 ] || [ -z "$RESULT" ]; then
  echo "FAILED (exit $RC). Full go test output:"; cat "$TMP"
  [ "$YES" = 0 ] && command -v pbcopy >/dev/null 2>&1 && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard - paste it into the chat.)"; }
  exit 1
fi
run "ls -l '$OUT'"
echo "$RESULT"
if [ "$YES" = 0 ]; then
  say "Done. Log: logs/rag/index-build.log"
  command -v pbcopy >/dev/null 2>&1 && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard - paste it into the chat.)"; }
fi
exit 0
FILEEOF
cat > "$STAGE/m2-tei-service.md" <<'FILEEOF'
# RAG M2 embedding service (step 2.4)

Governing doc: ADR-003. Manifest: `platform/ai/embeddings/kubernetes/tei-embeddings.yaml`.
Client: `ui/backend/ai/embed_tei.go` (tests: `embed_tei_test.go`, fake TEI server, no network).
Nothing is deployed by step 2.4 and Ask AI does not use the client yet. Step 2.5 deploys the pod on
Lima and the laptop and measures real memory; that is the gate for M2.

## Service
| Item | Value |
|---|---|
| Server | Hugging Face Text Embeddings Inference, image `ghcr.io/huggingface/text-embeddings-inference:cpu-1.9.4` (Apache-2.0) |
| Model | `BAAI/bge-small-en-v1.5` (MIT, 384 dimensions), revision `5c38ec7c405ec4b44b94cc5a9bb96e735b38267a` |
| Where | K3s, namespace `runshore-ai`, Deployment and Service `tei-embeddings` (port 80 to container 8080) |
| Start | `replicas: 0`: starts on first use; lexical search stays the fallback |
| Resources | CPU 250m request / 2 limit; memory 512Mi request / 768Mi limit (to be confirmed by step 2.5) |
| Model cache | PVC `tei-model-cache` (1Gi) at `/data`: a restart does not download the model again |
| Probes | startup (up to 5 minutes for the first download), readiness and liveness on `/health` |
| Hardening | no service-account token, no privilege escalation, all capabilities dropped, RuntimeDefault seccomp |

Pinned on purpose: another image or model revision can give different vectors. The index records the
model as `BAAI/bge-small-en-v1.5@<revision>`, so a new revision re-embeds every chunk once.

## Client
- `connectTEIEmbedder` calls `GET /info` and refuses a server that serves another model.
- `Embed` calls `POST /embed` with `normalize` and `truncate` on, in batches of at most 32 (or the
  server's `max_client_batch_size` if smaller), and checks one vector per text, 384 values, no NaN/Inf.
- Standard library only; every request has a timeout and a capped reply size; the URL may not carry
  credentials. Retries, circuit breaker and fallback belong to M3.

## Building the index with the real model (step 2.5 does this)
```
kubectl --context k3s apply -f platform/ai/embeddings/kubernetes/tei-embeddings.yaml
kubectl --context k3s -n runshore-ai scale deployment/tei-embeddings --replicas=1
kubectl --context k3s -n runshore-ai rollout status deployment/tei-embeddings --timeout=5m
kubectl --context k3s -n runshore-ai port-forward svc/tei-embeddings 18080:80
RAG_EMBED_URL=http://127.0.0.1:18080 bash tools/rag-index-build.sh
```
Without `RAG_EMBED_URL` the builder keeps the offline fake embedder (`fake-sha256-384`).
FILEEOF
echo "6 files written to the temp folder."

say "1. Inspect (read-only)"
run "go version"
grep -q 'type ragEmbedder interface' "$AIDIR/index.go" 2>/dev/null && grep -q 'func checkRAGVector(' "$AIDIR/index.go" \
  || stop "ui/backend/ai/index.go (step 2.3) not found or changed."
echo "Step 2.3 code present (ragEmbedder, checkRAGVector)."
for pair in "ui/backend/ai/index_test.go:$OLD_INDEX_TEST_SHA:index_test.go" "tools/rag-index-build.sh:$OLD_TOOL_SHA:rag-index-build.sh"; do
  rel="${pair%%:*}"; rest="${pair#*:}"; want_old="${rest%%:*}"; staged="${rest#*:}"
  [ -f "$REPO/$rel" ] || stop "$rel is missing."
  have="$(sha "$REPO/$rel")"
  if [ "$have" = "$want_old" ]; then echo "$rel: step 2.3 version (will be updated)."
  elif [ "$have" = "$(sha "$STAGE/$staged")" ]; then echo "$rel: already the step 2.4 version."
  else stop "$rel has local edits (sha256 $have); not overwriting it."; fi
done
CLASH="$(grep -l -E 'teiEmbedder|connectTEIEmbedder|teiInfo|teiDefaultModel|teiDefaultDims|teiMaxResponseBytes|fakeTEI|newFakeTEI|func sampleTexts\(|testTEISHA' "$AIDIR"/*.go 2>/dev/null | grep -v -E '/(embed_tei(_test)?|index_test)\.go$' || true)"
[ -z "$CLASH" ] || stop "these files already define TEI names: $CLASH"
echo "No clash."
for rel in "$MANIFEST_REL" "$DOC_REL" ui/backend/ai/embed_tei.go; do
  if g check-ignore -q "$rel"; then stop "$rel would be git-ignored."; fi
done
echo "New paths are not git-ignored."
echo "Pinned image tag exists on ghcr.io? (read-only; anonymous pull token is not printed)"
if command -v curl >/dev/null 2>&1; then
  printf '$ curl -sS --max-time 20 https://ghcr.io/token?scope=repository:huggingface/text-embeddings-inference:pull  (token kept in a variable)\n'
  GHCR_TOKEN="$(curl -s --max-time 20 'https://ghcr.io/token?scope=repository:huggingface/text-embeddings-inference:pull' 2>/dev/null | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')"
  printf '$ curl -sS -o /dev/null -w %%{http_code} -I --max-time 20 -H "Authorization: Bearer <token>" -H "Accept: <oci/docker manifest types>" https://ghcr.io/v2/huggingface/text-embeddings-inference/manifests/%s\n' "$TEI_IMAGE_TAG"
  CODE="$(curl -s -o /dev/null -w '%{http_code}' -I --max-time 20 -H "Authorization: Bearer ${GHCR_TOKEN}" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
    "https://ghcr.io/v2/huggingface/text-embeddings-inference/manifests/$TEI_IMAGE_TAG" 2>/dev/null)"
  unset GHCR_TOKEN
  if [ "$CODE" = 200 ]; then echo "image text-embeddings-inference:$TEI_IMAGE_TAG: found (HTTP 200)"; else echo "WARNING: image tag check returned HTTP ${CODE:-000} (000 = not reachable; step 2.5 needs it; this step continues)"; fi
  printf '$ curl -s -o /dev/null -w %%{http_code} -I --max-time 20 https://huggingface.co/%s/resolve/%s/config.json\n' "$MODEL_ID" "$MODEL_REV"
  CODE="$(curl -s -o /dev/null -w '%{http_code}' -I --max-time 20 "https://huggingface.co/$MODEL_ID/resolve/$MODEL_REV/config.json" 2>/dev/null)"
  case "$CODE" in 200|302|307) echo "model $MODEL_ID@${MODEL_REV:0:7}: found (HTTP $CODE)";;
    *) echo "WARNING: model revision check returned HTTP ${CODE:-000} (000 = not reachable; step 2.5 needs it; this step continues)";; esac
else
  echo "WARNING: curl not found; skipped the image and model checks."
fi
run "git -C '$REPO' status --short -- ui/backend/ai platform/ai docs/ai/retrieval | head -20"

say "2. Write the files (backup first; skip if identical)"
NAMES=(tei-embeddings.yaml embed_tei.go embed_tei_test.go index_test.go rag-index-build.sh m2-tei-service.md)
DESTS=("$REPO/$MANIFEST_REL" "$AIDIR/embed_tei.go" "$AIDIR/embed_tei_test.go" "$AIDIR/index_test.go" "$TOOL" "$REPO/$DOC_REL")
EXISTED=()
for i in "${!DESTS[@]}"; do
  if [ -f "${DESTS[$i]}" ]; then EXISTED[$i]=1; cp -p "${DESTS[$i]}" "$BK/${NAMES[$i]}"; else EXISTED[$i]=0; fi
done
echo "Backups (where a file existed): logs/rag/backups/$TS/"
for i in "${!DESTS[@]}"; do
  if cmp -s "$STAGE/${NAMES[$i]}" "${DESTS[$i]}" 2>/dev/null; then echo "${NAMES[$i]}: already up to date."
  else run "cp '$STAGE/${NAMES[$i]}' '${DESTS[$i]}'"; fi
done
run "chmod +x '$TOOL'"

rollback() {
  say "FAILED at: $1 - rolling back"
  for i in "${!DESTS[@]}"; do
    if [ "${EXISTED[$i]}" = 1 ]; then run "cp -p '$BK/${NAMES[$i]}' '${DESTS[$i]}'"; else run "rm -f '${DESTS[$i]}'"; fi
  done
  echo "Rolled back. Nothing committed. Log: $LOG"
  finish_clip
  exit 1
}

say "3. Checks: gofmt, vet, TEI + index tests, ai tests, build, full test suite"
OUTF="$(cd "$BACKEND" && gofmt -l ai/embed_tei.go ai/embed_tei_test.go ai/index_test.go 2>&1)"; RC=$?
printf '$ gofmt -l ai/embed_tei.go ai/embed_tei_test.go ai/index_test.go\n%s\n' "${OUTF:-(clean)}"
{ [ $RC -eq 0 ] && [ -z "$OUTF" ]; } || rollback "gofmt"
run "cd '$BACKEND' && go vet ./ai/" || rollback "go vet"
run "cd '$BACKEND' && go test -count=1 -run 'TEI|RAGIndex' -v ./ai/ 2>&1 | grep -E '^(--- |ok|FAIL)'" || rollback "TEI and index tests"
run "cd '$BACKEND' && go test -count=1 ./ai/" || rollback "go test ./ai/"
run "cd '$BACKEND' && go build ./..." || rollback "go build"
run "cd '$BACKEND' && go test -count=1 ./..." || rollback "go test ./... (full suite)"

say "4. Regression gate: fake-embedder index build still works; a rebuild changes nothing"
run "env -u RAG_EMBED_URL bash '$TOOL' --yes > '$STAGE/b1.txt' 2>&1" || { cat "$STAGE/b1.txt"; rollback "index build 1"; }
grep -E '^(Embedder|RAG_INDEX_RESULT)' "$STAGE/b1.txt" | cut -c1-200
run "env -u RAG_EMBED_URL bash '$TOOL' --yes > '$STAGE/b2.txt' 2>&1" || { cat "$STAGE/b2.txt"; rollback "index build 2"; }
R2="$(grep -o 'RAG_INDEX_RESULT.*' "$STAGE/b2.txt" | tail -1)"
echo "$R2" | cut -c1-200
{ [ "$(field embedded "$R2")" = 0 ] && [ "$(field written "$R2")" = "false" ] && [ "$(field model "$R2")" = "fake-sha256-384" ]; } \
  || rollback "regression gate (want model=fake-sha256-384, embedded=0, written=false)"
echo "GATE PASSED: fake build unchanged ($(field chunks "$R2") chunks reused, file not rewritten)."

say "5. Scan the new and changed files for secret-like text"
if grep -n -i -E 'AKIA[0-9A-Z]{12,}|BEGIN [A-Z ]*PRIVATE KEY|hf_[A-Za-z0-9]{20,}|(password|passwd|secret|api[_-]?key)[[:space:]]*[:=]' "${DESTS[@]}"; then rollback "secret scan"; else echo "clean"; fi

say "6. Commit (checks and gate passed - no second prompt)"
CANDIDATES=(
  "$MANIFEST_REL"
  "ui/backend/ai/embed_tei.go"
  "ui/backend/ai/embed_tei_test.go"
  "ui/backend/ai/index_test.go"
  "tools/rag-index-build.sh"
  "tools/rag-m2-05-tei.sh"
  "$DOC_REL"
)
TO_COMMIT=()
for p in "${CANDIDATES[@]}"; do
  [ -e "$REPO/$p" ] || continue
  [ -n "$(g status --porcelain -- "$p")" ] && TO_COMMIT+=("$p")
done
if [ "${#TO_COMMIT[@]}" -eq 0 ]; then
  echo "Nothing to commit: everything is already committed."
else
  printf 'RAG M2 step 2.4: TEI embedding service manifest + Go HTTP client (not deployed, not yet used by Ask AI)\n' > "$STAGE/msg.txt"
  run "git -C '$REPO' add -- ${TO_COMMIT[*]}"
  run "git -C '$REPO' diff --cached --stat -- ${TO_COMMIT[*]}"
  run "git -C '$REPO' -c user.name='$AUTHOR_NAME' -c user.email='$AUTHOR_EMAIL' commit -F '$STAGE/msg.txt' -- ${TO_COMMIT[*]}" \
    || { g reset -q -- "${TO_COMMIT[@]}"; echo "Commit failed. Files are in place; nothing committed."; finish_clip; exit 1; }
  if [ "$(g show --name-only --format= HEAD | sed '/^$/d' | sort)" = "$(printf '%s\n' "${TO_COMMIT[@]}" | sort)" ]; then
    echo "OK: exactly ${#TO_COMMIT[@]} file(s)."
  else
    echo "MISMATCH: commit has unexpected files - undoing the commit (files stay in place)."; g reset --soft HEAD~1; finish_clip; exit 1
  fi
fi
run "git -C '$REPO' log -2 --format='%h %an <%ae> | %s'"
echo "Still staged but NOT committed (left alone):"
run "git -C '$REPO' diff --cached --name-only"
echo "Not pushed. Remote: unchanged. Nothing deployed to K3s."

say "Done. Log: logs/rag/m2-05-tei.log"
finish_clip
exit 0
