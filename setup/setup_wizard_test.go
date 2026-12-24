package main

// setup_wizard_test.go -- the whole wizard driven by real key presses against
// a fake platform API (same JSON shapes as ui/backend/routes/admin_credentials.go).

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	tea "charm.land/bubbletea/v2"
)

type fakePlatform struct {
	mu      sync.Mutex
	stored  map[string]string
	posts   []string
	licence []byte
	queries []string
}

func (f *fakePlatform) server(t *testing.T) *httptest.Server {
	reg := []credItem{
		{Key: "NEW_RELIC_LICENSE_KEY", Label: "New Relic License Key", Help: "one.newrelic.com -> API keys", Secret: true, Tools: []string{"newrelic"}},
		{Key: "PMM_SERVER_TOKEN", Label: "PMM Server Token", Help: "PMM -> Service accounts", Secret: true, Databases: []string{"mysql", "postgres", "mongodb"}, Tools: []string{"pmm"}},
		{Key: "NEW_RELIC_INSERT_KEY", Label: "New Relic Insert Key", Help: "API keys", Secret: true, Databases: []string{"mongodb"}, Tools: []string{"newrelic"}},
		{Key: "GCP_PROJECT", Label: "GCP Project ID", Help: "project picker", Secret: false},
		{Key: "SPLUNK_ADMIN_PASSWORD", Label: "Splunk Admin Password", Help: "choose one", Secret: true, Tools: []string{"splunk"}},
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/admin/credentials":
			f.queries = append(f.queries, r.URL.RawQuery)
			out := []credItem{}
			for _, c := range reg {
				if c.Key == "GCP_PROJECT" && r.URL.Query().Get("scope") != "gcp" {
					continue // the real API filters by scope
				}
				c.Configured = f.stored[c.Key] != ""
				out = append(out, c)
			}
			json.NewEncoder(w).Encode(map[string]any{"credentials": out, "splunk_license_help": "splunk.com -> Licenses"})
		case r.Method == http.MethodPost && r.URL.Path == "/api/v1/admin/credentials":
			var body struct{ Key, Value string }
			json.NewDecoder(r.Body).Decode(&body)
			f.posts = append(f.posts, body.Key)
			if len(body.Value) < 20 && body.Key == "NEW_RELIC_LICENSE_KEY" {
				json.NewEncoder(w).Encode(map[string]any{"success": false, "reason": "too short"})
				return
			}
			f.stored[body.Key] = body.Value
			json.NewEncoder(w).Encode(map[string]any{"success": true, "reason": "format looks valid"})
		case r.Method == http.MethodPost && r.URL.Path == "/api/v1/admin/credentials/splunk-license":
			file, _, err := r.FormFile("file")
			if err != nil {
				t.Errorf("licence upload without form field 'file': %v", err)
				return
			}
			f.licence, _ = io.ReadAll(file)
			json.NewEncoder(w).Encode(map[string]any{"success": true, "reason": "License file saved"})
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	t.Setenv("DBPLAT_API_URL", srv.URL)
	return srv
}

// drive sends one message and runs any command it returns (like the real
// program does), feeding the result back in.
func drive(t *testing.T, m model, msg tea.Msg) model {
	t.Helper()
	next, cmd := m.Update(msg)
	m = next.(model)
	for i := 0; cmd != nil && i < 5; i++ {
		res := cmd()
		if res == nil {
			break
		}
		if _, quit := res.(tea.QuitMsg); quit {
			break
		}
		next, cmd = m.Update(res)
		m = next.(model)
	}
	return m
}

func keys(t *testing.T, m model, ks ...string) model {
	t.Helper()
	for _, k := range ks {
		var msg tea.KeyPressMsg
		switch k {
		case "up":
			msg = tea.KeyPressMsg{Code: tea.KeyUp}
		case "down":
			msg = tea.KeyPressMsg{Code: tea.KeyDown}
		case "right":
			msg = tea.KeyPressMsg{Code: tea.KeyRight}
		case "enter":
			msg = tea.KeyPressMsg{Code: tea.KeyEnter}
		case "esc":
			msg = tea.KeyPressMsg{Code: tea.KeyEscape}
		case "space":
			msg = tea.KeyPressMsg{Code: tea.KeySpace, Text: " "}
		case "backspace":
			msg = tea.KeyPressMsg{Code: tea.KeyBackspace}
		default:
			msg = tea.KeyPressMsg{Code: rune(k[0]), Text: k}
		}
		m = drive(t, m, msg)
	}
	return m
}

func screen(m model) string { return plainView(m) }

func gcpWithMySQLAndNewRelicAndPMM(t *testing.T) model {
	t.Helper()
	m := startScreen(t, "", "")
	m = keys(t, m, "down", "right", "enter") // GCP
	m = keys(t, m, "n")                      // -> databases
	m = keys(t, m, "space", "n")             // MySQL -> monitoring
	m = keys(t, m, "space", "down", "space") // PMM + New Relic
	return keys(t, m, "n")                   // -> credentials (loads from the platform)
}

func TestWizardNeedsAnEnvironmentFirst(t *testing.T) {
	m := startScreen(t, "", "")
	m = keys(t, m, "n")
	if m.wiz.step != stepEnvironment {
		t.Fatal("N without a chosen environment must stay on the environment screen")
	}
}

func TestWizardShowsOnlyCredentialsForTheSelection(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{}}
	f.server(t)
	m := gcpWithMySQLAndNewRelicAndPMM(t)
	v := screen(m)
	for _, want := range []string{"CREDENTIALS -- gcp · MySQL · PMM, New Relic", "New Relic License Key", "PMM Server Token", "GCP Project ID", "Where to find it: one.newrelic.com"} {
		if !strings.Contains(v, want) {
			t.Errorf("credentials screen should show %q:\n%s", want, v)
		}
	}
	for _, not := range []string{"Insert Key", "Splunk"} { // MongoDB-only, Splunk not chosen
		if strings.Contains(v, not) {
			t.Errorf("%q must not show for MySQL + PMM + New Relic", not)
		}
	}
	if len(f.queries) == 0 || f.queries[0] != "scope=gcp" {
		t.Errorf("asked the platform with %v, want scope=gcp", f.queries)
	}
}

func TestWizardSavesThroughThePlatformAndNeverShowsTheSecret(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{}}
	f.server(t)
	m := gcpWithMySQLAndNewRelicAndPMM(t)
	const secret = "0123456789abcdef0123456789abcdefNRAL"
	m = keys(t, m, "enter") // edit the first item (New Relic licence)
	m = drive(t, m, tea.PasteMsg{Content: secret + "\n"})
	if v := screen(m); strings.Contains(v, secret) || !strings.Contains(v, strings.Repeat("•", len(secret))) {
		t.Fatalf("secret must be masked while typing:\n%s", v)
	}
	m = keys(t, m, "enter")
	if f.stored["NEW_RELIC_LICENSE_KEY"] != secret {
		t.Fatalf("not saved through the platform API: %v", f.posts)
	}
	v := screen(m)
	if strings.Contains(v, secret) || !strings.Contains(v, "✓ format looks valid") || !strings.Contains(v, "configured") {
		t.Fatalf("after saving: expected confirmation and 'configured', no secret:\n%s", v)
	}
}

func TestWizardShowsWhyASaveWasRejected(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{}}
	f.server(t)
	m := gcpWithMySQLAndNewRelicAndPMM(t)
	m = keys(t, m, "enter", "s", "h", "o", "r", "t", "x", "backspace", "enter")
	if !strings.Contains(screen(m), "✗ too short") || f.stored["NEW_RELIC_LICENSE_KEY"] != "" {
		t.Fatalf("rejected value must show the platform's reason and save nothing:\n%s", screen(m))
	}
}

func TestWizardNonSecretIsVisibleAndEscCancels(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{}}
	f.server(t)
	m := gcpWithMySQLAndNewRelicAndPMM(t)
	m = keys(t, m, "down", "down", "enter") // GCP Project ID (not secret)
	m = drive(t, m, tea.PasteMsg{Content: "my-project"})
	if !strings.Contains(screen(m), "my-project") {
		t.Error("non-secret values may be shown while typing")
	}
	m = keys(t, m, "esc")
	if m.wiz.editing || len(f.posts) != 0 {
		t.Error("Esc must cancel without saving")
	}
}

func TestWizardSplunkLicenceUpload(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{}}
	f.server(t)
	lic := filepath.Join(t.TempDir(), "my.lic")
	os.WriteFile(lic, []byte("<license><payload/></license>"), 0o600)
	m := startScreen(t, "", "")
	m = keys(t, m, "enter", "n", "down", "space", "n", "down", "down", "space", "n") // Kubernetes, PostgreSQL, Splunk (every database needs a tool)
	v := screen(m)
	if !strings.Contains(v, "Splunk Admin Password") || !strings.Contains(v, "Splunk licence file") {
		t.Fatalf("Splunk selected: password and licence rows expected:\n%s", v)
	}
	m = keys(t, m, "down", "enter")
	m = drive(t, m, tea.PasteMsg{Content: lic})
	m = keys(t, m, "enter")
	if string(f.licence) != "<license><payload/></license>" || !strings.Contains(screen(m), "License file saved") {
		t.Fatalf("licence not uploaded through the platform:\n%s", screen(m))
	}
}

func TestWizardPlatformNotRunning(t *testing.T) {
	t.Setenv("DBPLAT_API_URL", "http://127.0.0.1:1")
	m := gcpWithMySQLAndNewRelicAndPMM(t)
	v := screen(m)
	if !strings.Contains(v, "Cannot reach the platform") || !strings.Contains(v, "manage-stack.sh full") {
		t.Fatalf("must explain how to start the platform:\n%s", v)
	}
	m = keys(t, m, "enter")
	if m.wiz.editing {
		t.Error("cannot edit while the platform is unreachable")
	}
}

func TestWizardSummaryAndBack(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{"PMM_SERVER_TOKEN": "glsa_x", "NEW_RELIC_LICENSE_KEY": "0123456789abcdef0123456789abcdefNRAL"}}
	f.server(t)
	m := gcpWithMySQLAndNewRelicAndPMM(t)
	m = keys(t, m, "n")
	v := screen(m)
	for _, want := range []string{"SUMMARY", "Environment : GCP", "Databases   : MySQL", "Monitoring  : PMM, New Relic", "2 of 3 set", "Still missing: GCP Project ID", "ADMIN", "http://localhost:5173"} {
		if !strings.Contains(v, want) {
			t.Errorf("summary should show %q:\n%s", want, v)
		}
	}
	m = keys(t, m, "esc", "esc", "esc", "esc")
	if m.wiz.step != stepEnvironment {
		t.Errorf("Esc should walk back to the environment screen, at step %d", m.wiz.step)
	}
	m = keys(t, m, "q")
	if !m.quitting {
		t.Error("q quits")
	}
}

func TestWizardFitsAStandardTerminal(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{}}
	f.server(t)
	m := gcpWithMySQLAndNewRelicAndPMM(t)
	m = keys(t, m, "enter")
	if n := strings.Count(screen(m), "\n"); n > 24 {
		t.Errorf("credentials screen is %d lines, want <= 24", n)
	}
}

// The whole wizard with only the arrow keys and Enter.
func TestWizardArrowsAndEnterOnly(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{"NEW_RELIC_LICENSE_KEY": "0123456789abcdef0123456789abcdefNRAL"}} // a chosen tool needs its key before Finish
	f.server(t)
	m := startScreen(t, "", "")
	m = keys(t, m, "down", "right", "enter") // choose GCP
	if !strings.Contains(screen(m), "Press Enter again to continue") {
		t.Fatalf("aligned choice should say how to continue:\n%s", screen(m))
	}
	m = keys(t, m, "enter") // continue
	if m.wiz.step != stepDatabases {
		t.Fatal("second Enter on the chosen tile should open Databases")
	}
	m = keys(t, m, "down", "enter", "down", "down", "down", "enter") // tick PostgreSQL, go to Continue (MySQL would need PMM)
	if m.wiz.step != stepTools || len(selectedIDs(m.wiz.databases)) != 1 {
		t.Fatalf("Enter ticks, Continue moves on: step %d, %v", m.wiz.step, selectedIDs(m.wiz.databases))
	}
	m = keys(t, m, "down", "enter", "down", "down", "down", "enter") // tick New Relic, Continue
	if m.wiz.step != stepCredentials || selectedLabels(m.wiz.tools) != "New Relic" {
		t.Fatalf("tools: step %d, %s", m.wiz.step, selectedLabels(m.wiz.tools))
	}
	items := m.wiz.visibleCredentials()
	for range items {
		m = keys(t, m, "down")
	}
	if !strings.Contains(screen(m), "› Continue →") {
		t.Fatalf("Continue row should be highlighted:\n%s", screen(m))
	}
	m = keys(t, m, "enter")
	if m.wiz.step != stepDone {
		t.Fatal("Enter on Continue should open the summary")
	}
	m = keys(t, m, "enter")
	if !m.quitting {
		t.Error("Enter on the summary finishes")
	}
}
