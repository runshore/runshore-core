package routes

import (
	"net/http"
	"strings"
	"testing"
)

func TestTEIPostAcceptsOnlyOnAndOffAsJSON(t *testing.T) {
	cases := []struct {
		name, ctype, body string
		running           bool
		want              int
		script            string
	}{
		{"on", "application/json", `{"action":"on"}`, false, 200, "bash scripts/maintenance/tei_control.sh on"},
		{"off with charset", "application/json; charset=utf-8", `{"action":"off"}`, false, 200, "bash scripts/maintenance/tei_control.sh off"},
		{"status is GET only", "application/json", `{"action":"status"}`, false, 400, ""},
		{"unknown action", "application/json", `{"action":"scale"}`, false, 400, ""},
		{"case matters", "application/json", `{"action":"ON"}`, false, 400, ""},
		{"command text is not an action", "application/json", `{"action":"on; rm -rf /"}`, false, 400, ""},
		{"extra field", "application/json", `{"action":"on","script":"x"}`, false, 400, ""},
		{"not json body", "application/json", `action=on`, false, 400, ""},
		{"empty body", "application/json", ``, false, 400, ""},
		{"too long", "application/json", `{"action":"on"}` + strings.Repeat(" ", 300), false, 400, ""},
		{"form post from another site", "application/x-www-form-urlencoded", `{"action":"on"}`, false, 415, ""},
		{"text/plain", "text/plain", `{"action":"on"}`, false, 415, ""},
		{"no content type", "", `{"action":"on"}`, false, 415, ""},
		{"already running", "application/json", `{"action":"off"}`, true, 409, ""},
	}
	for _, c := range cases {
		d := decideTEIPost(c.ctype, []byte(c.body), c.running)
		if d.Status != c.want {
			t.Errorf("%s: status %d, want %d", c.name, d.Status, c.want)
		}
		if d.Script != c.script {
			t.Errorf("%s: script %q, want %q", c.name, d.Script, c.script)
		}
		if d.Status != http.StatusOK && d.Error == "" {
			t.Errorf("%s: a refusal needs a message", c.name)
		}
	}
}

// Whatever the request says, the only scripts that can ever run are these three.
func TestTEIScriptsAreFixed(t *testing.T) {
	want := map[string]string{
		"on":     "bash scripts/maintenance/tei_control.sh on",
		"off":    "bash scripts/maintenance/tei_control.sh off",
		"status": "bash scripts/maintenance/tei_control.sh status",
	}
	if len(teiScripts) != len(want) {
		t.Fatalf("teiScripts has %d entries, want %d", len(teiScripts), len(want))
	}
	for k, v := range want {
		if teiScripts[k] != v {
			t.Errorf("teiScripts[%q] = %q, want %q", k, teiScripts[k], v)
		}
	}
}
