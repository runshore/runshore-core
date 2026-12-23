package routes

// runshore-setup-checklist-v1

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func checklistByID(items []checklistItem) map[string]checklistItem {
	m := map[string]checklistItem{}
	for _, it := range items {
		m[it.ID] = it
	}
	return m
}

func writeTestFile(t *testing.T, path, body string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestSetupChecklistEmptyMachine(t *testing.T) {
	items := checklistByID(buildSetupChecklist(checklistEnv{
		repoRoot:     t.TempDir(),
		home:         t.TempDir(),
		settingIsSet: func(string) bool { return false },
	}))
	for id, want := range map[string]string{
		"anthropic_key": "missing", "anthropic_model": "ok", // runshore-default-model-v1: the default model is used
		"app_django": "warn", "app_wordpress": "warn", "app_idurar": "warn",
	} {
		if items[id].Status != want {
			t.Errorf("%s: status %q, want %q", id, items[id].Status, want)
		}
	}
	if items["anthropic_model"].Field != "ANTHROPIC_MODEL" {
		t.Errorf("model row must point at the ANTHROPIC_MODEL field")
	}
}

func TestSetupChecklistEverythingPresentNeverShowsValues(t *testing.T) {
	repo, home := t.TempDir(), t.TempDir()
	writeTestFile(t, filepath.Join(repo, "apps/django/application/.env"), "DJANGO_ADMIN_PASSWORD=s3cr3t-django\n")
	writeTestFile(t, filepath.Join(home, ".runshore-apps/wordpress-admin.env"), "WP_ADMIN_USER=admin\nWP_ADMIN_PASSWORD=s3cr3t-wp\n")
	list := buildSetupChecklist(checklistEnv{
		repoRoot:     repo,
		home:         home,
		settingIsSet: func(string) bool { return true },
	})
	items := checklistByID(list)
	for _, id := range []string{"anthropic_key", "anthropic_model", "app_django", "app_wordpress"} {
		if items[id].Status != "ok" {
			t.Errorf("%s: status %q, want ok (%s)", id, items[id].Status, items[id].Detail)
		}
	}
	for _, it := range list {
		if strings.Contains(it.Detail, "s3cr3t") {
			t.Fatalf("%s shows a password value: %q", it.ID, it.Detail)
		}
	}
}

func TestAnthropicModelIsAnAdminField(t *testing.T) {
	var def *credentialDef
	for i := range credentialRegistry {
		if credentialRegistry[i].Key == "ANTHROPIC_MODEL" {
			def = &credentialRegistry[i]
		}
	}
	if def == nil || def.Secret || credentialHelp["ANTHROPIC_MODEL"] == "" {
		t.Fatalf("ANTHROPIC_MODEL must be a visible (non-secret) ADMIN field with help text")
	}
	if ok, _, checked := checkValueFormat("ANTHROPIC_MODEL", "gpt-4"); !checked || ok {
		t.Errorf("a non-Claude model name must be refused")
	}
	if ok, _, _ := checkValueFormat("ANTHROPIC_MODEL", "claude-sonnet-5-5"); !ok {
		t.Errorf("claude-sonnet-5-5 must be accepted")
	}
}
