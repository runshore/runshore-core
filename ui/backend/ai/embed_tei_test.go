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
	if c.Resources.Requests["memory"] != "576Mi" || c.Resources.Limits["memory"] != "1024Mi" || c.Resources.Limits["cpu"] == "" {
		t.Fatalf("resources %+v: want the M2.5-measured memory 576Mi/1024Mi and a CPU limit", c.Resources)
	}
	if c.StartupProbe == nil || c.ReadinessProbe == nil || c.LivenessProbe == nil {
		t.Fatal("want startup, readiness and liveness probes")
	}
	if c.SecurityCtx.AllowPrivilegeEscalation == nil || *c.SecurityCtx.AllowPrivilegeEscalation {
		t.Fatal("allowPrivilegeEscalation must be false")
	}
}
