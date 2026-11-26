package main

import (
	"strings"
	"testing"
)

func TestSelectionRules(t *testing.T) {
	dbs := newWizardState().databases  // mysql, postgres, mongodb, sybase
	tools := toolChoices("kubernetes") // pmm, newrelic, splunk
	if selectionProblem(stepDatabases, dbs, tools) == "" {
		t.Error("no database selected must be refused")
	}
	dbs[1].on = true // postgres
	if p := selectionProblem(stepDatabases, dbs, tools); p != "" {
		t.Errorf("one database is enough, got %q", p)
	}
	if selectionProblem(stepTools, dbs, tools) == "" {
		t.Error("no monitoring tool must be refused")
	}
	tools[1].on = true // newrelic
	if p := selectionProblem(stepTools, dbs, tools); p != "" {
		t.Errorf("postgres + New Relic is fine, got %q", p)
	}
	dbs[0].on = true // mysql
	if selectionProblem(stepTools, dbs, tools) == "" {
		t.Error("MySQL without PMM must be refused")
	}
	tools[0].on = true // pmm
	if p := selectionProblem(stepTools, dbs, tools); p != "" {
		t.Errorf("MySQL + PMM is fine, got %q", p)
	}
}

// Key-driven, like the real program.
func TestWizardNeedsADatabaseAndATool(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{}}
	f.server(t)
	m := startScreen(t, "", "")
	m = keys(t, m, "enter", "n", "n") // Kubernetes, Continue with no database
	if m.wiz.step != stepDatabases || !strings.Contains(screen(m), "Pick at least one database") {
		t.Fatalf("no database: must stay and say why (step %d):\n%s", m.wiz.step, screen(m))
	}
	m = keys(t, m, "down", "space", "n", "n") // PostgreSQL, Continue with no tool
	if m.wiz.step != stepTools || !strings.Contains(screen(m), "Pick at least one monitoring tool") {
		t.Fatalf("no tool: must stay and say why (step %d):\n%s", m.wiz.step, screen(m))
	}
	m = keys(t, m, "down", "space", "n") // New Relic
	if m.wiz.step != stepCredentials {
		t.Fatalf("PostgreSQL + New Relic should continue, at step %d", m.wiz.step)
	}
}

func TestWizardMySQLNeedsPMM(t *testing.T) {
	f := &fakePlatform{stored: map[string]string{}}
	f.server(t)
	m := startScreen(t, "", "")
	m = keys(t, m, "down", "right", "enter", "n") // GCP -> databases
	m = keys(t, m, "space", "n")                  // MySQL -> monitoring
	if !strings.Contains(screen(m), "MySQL is deployed with PMM.") {
		t.Errorf("monitoring screen should say MySQL comes with PMM:\n%s", screen(m))
	}
	m = keys(t, m, "down", "space", "n") // New Relic only
	if m.wiz.step != stepTools || !strings.Contains(screen(m), "tick PMM") {
		t.Fatalf("MySQL without PMM must stay and say why (step %d):\n%s", m.wiz.step, screen(m))
	}
	m = keys(t, m, "up", "space", "n") // add PMM
	if m.wiz.step != stepCredentials || selectedLabels(m.wiz.tools) != "PMM, New Relic" {
		t.Fatalf("MySQL + PMM + New Relic should continue: step %d, %s", m.wiz.step, selectedLabels(m.wiz.tools))
	}
}
