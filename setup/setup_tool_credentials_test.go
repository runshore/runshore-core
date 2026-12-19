package main

import (
	"strings"
	"testing"

	tea "charm.land/bubbletea/v2"
)

// PostgreSQL + New Relic: setup will not finish until the New Relic key is saved.
func TestWizardToolCredentialsRequired(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{}}
	f.server(t)
	m := startScreen(t, "", "")
	m = keys(t, m, "enter", "n")         // Kubernetes -> databases
	m = keys(t, m, "down", "space", "n") // PostgreSQL -> monitoring
	m = keys(t, m, "down", "space", "n") // New Relic -> credentials
	m = keys(t, m, "n")                  // try to finish without the key
	if m.wiz.step != stepCredentials || !strings.Contains(screen(m), "New Relic License Key") || !strings.Contains(screen(m), "Needed for the monitoring tools you chose") {
		t.Fatalf("must stay on Credentials and name the missing key (step %d):\n%s", m.wiz.step, screen(m))
	}
	m = keys(t, m, "enter")
	m = drive(t, m, tea.PasteMsg{Content: "0123456789abcdef0123456789abcdefNRAL"})
	m = keys(t, m, "enter")
	if f.stored["NEW_RELIC_LICENSE_KEY"] == "" {
		t.Fatal("key not saved")
	}
	m = keys(t, m, "n")
	if m.wiz.step != stepDone {
		t.Fatalf("with the key saved, setup should reach the summary (step %d):\n%s", m.wiz.step, screen(m))
	}
}

// MySQL + PMM: the PMM token can only be created in PMM after PMM DEPLOY, so
// setup finishes without it and the summary says to add it later.
func TestWizardPMMTokenAfterDeploy(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{}}
	f.server(t)
	m := startScreen(t, "", "")
	m = keys(t, m, "enter", "n", "space", "n", "space", "n", "n") // Kubernetes, MySQL, PMM, finish
	if m.wiz.step != stepDone || !strings.Contains(screen(m), "Later: PMM Server Token") {
		t.Fatalf("setup must finish without the PMM token and list it under Later (step %d):\n%s", m.wiz.step, screen(m))
	}
}
