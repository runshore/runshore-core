package routes

// admin_setup_checklist.go (runshore-setup-checklist-v1) -- the checklist at the top of ADMIN.
//
// One row for each thing a customer supplies, or must check, before everything works:
// the ASK AI key and model and the logins of the demo apps. Status only: a value is never returned -- only whether it is there and
// where it is kept. GET /api/v1/admin/setup-checklist

import (
	"bufio"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"database-assessment-platform/ai"
	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

type checklistItem struct {
	ID     string `json:"id"`
	Label  string `json:"label"`
	Status string `json:"status"` // ok | missing | warn
	Detail string `json:"detail"`
	Field  string `json:"field,omitempty"` // the ADMIN field to fill in, when there is one
}

// checklistEnv is what the checklist reads; tests pass their own.
type checklistEnv struct {
	repoRoot     string
	home         string
	settingIsSet func(name string) bool // ASK AI's own lookup
}

func buildSetupChecklist(env checklistEnv) []checklistItem {
	var items []checklistItem
	add := func(id, label, status, detail, field string) {
		items = append(items, checklistItem{ID: id, Label: label, Status: status, Detail: detail, Field: field})
	}

	// ASK AI: the same lookup ASK AI uses (secrets.env, anthropic.env, environment).
	if env.settingIsSet("ANTHROPIC_API_KEY") {
		add("anthropic_key", "Anthropic API key (ASK AI)", "ok", "Set.", "ANTHROPIC_API_KEY")
	} else {
		add("anthropic_key", "Anthropic API key (ASK AI)", "missing",
			"Not set: ASK AI cannot answer (everything else works without it).", "ANTHROPIC_API_KEY")
	}
	if env.settingIsSet("ANTHROPIC_MODEL") { // runshore-default-model-v1
		add("anthropic_model", "Anthropic model (ASK AI)", "ok",
			"Set in ADMIN (overrides the default "+ai.DefaultModel+").", "ANTHROPIC_MODEL")
	} else {
		add("anthropic_model", "Anthropic model (ASK AI)", "ok",
			"Default: "+ai.DefaultModel+" (set Anthropic Model to use another).", "ANTHROPIC_MODEL")
	}

	// Demo app logins: where each password is kept (never the password).
	if envFileHasValue(filepath.Join(env.repoRoot, "apps/django/application/.env"), "DJANGO_ADMIN_PASSWORD") {
		add("app_django", "Django login", "ok",
			"User admin; password in apps/django/application/.env (DJANGO_ADMIN_PASSWORD).", "")
	} else {
		add("app_django", "Django login", "warn", "Not created yet: Start Django once (APPS) to create it.", "")
	}
	if envFileHasValue(filepath.Join(env.home, ".runshore-apps/wordpress-admin.env"), "WP_ADMIN_PASSWORD") {
		add("app_wordpress", "WordPress login", "ok",
			"User admin; password in ~/.runshore-apps/wordpress-admin.env (WP_ADMIN_PASSWORD).", "")
	} else {
		add("app_wordpress", "WordPress login", "warn",
			"Not created by RunShore yet: Start WordPress once (APPS) to create it.", "")
	}
	add("app_idurar", "IDURAR login", "warn",
		"Uses IDURAR's own demo account admin@demo.com with its public demo password: change it in IDURAR Settings.", "")
	return items
}

// envFileHasValue: KEY=<something> is in the file. The value is not kept.
func envFileHasValue(path, key string) bool {
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	defer f.Close()
	found := false
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if v, ok := strings.CutPrefix(line, key+"="); ok {
			found = strings.TrimSpace(v) != ""
		}
	}
	return found
}

// RegisterAdminSetupChecklist registers GET /api/v1/admin/setup-checklist.
func RegisterAdminSetupChecklist(r *gin.Engine) {
	r.GET("/api/v1/admin/setup-checklist", func(c *gin.Context) {
		repoRoot, err := execution.RepositoryRoot()
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
			return
		}
		home, _ := os.UserHomeDir()
		c.JSON(http.StatusOK, gin.H{"items": buildSetupChecklist(checklistEnv{
			repoRoot:     repoRoot,
			home:         home,
			settingIsSet: ai.SettingIsSet,
		})})
	})
}
