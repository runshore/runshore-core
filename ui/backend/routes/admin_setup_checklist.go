package routes

// admin_setup_checklist.go (runshore-setup-checklist-v1) -- the checklist at the top of ADMIN.
//
// One row for each thing a customer supplies, or must check, before everything works:
// the ASK AI key and model, the SAP ASE installer, SAP jConnect, and the logins of the
// demo apps. Status only: a value is never returned -- only whether it is there and
// where it is kept. GET /api/v1/admin/setup-checklist

import (
	"bufio"
	"context"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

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
	values       map[string]string                   // secrets.env (ADMIN)
	settingIsSet func(name string) bool              // ASK AI's own lookup
	secretExists func(ns, name string) (bool, error) // a Kubernetes Secret, by name
}

const (
	jconnRepoPath  = "observability/newrelic/registration/kubernetes/sybase/nri-db-build/jconn42.jar"
	jconnMavenPath = ".m2/repository/com/sybase/jconn42/16.1/jconn42-16.1.jar"
)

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

	// SAP ASE installer (runshore-sap-media-v1): the same rule as scripts/install/sap_media.sh resolve.
	archive, fromSetting := resolveASEMedia(env.values["SYBASE_ASE_MEDIA"], env.repoRoot, env.home)
	switch {
	case nonEmptyFile(archive) && fromSetting:
		add("sybase_media", "SAP ASE installer", "ok", "Found: "+archive, "SYBASE_ASE_MEDIA")
	case nonEmptyFile(archive):
		add("sybase_media", "SAP ASE installer", "ok", "Found in software/sybase/media (setup put it there).", "SYBASE_ASE_MEDIA")
	case fromSetting:
		add("sybase_media", "SAP ASE installer", "warn",
			"[RS-SAP-008] The setting points to a place with no installer: "+archive+
				". Fix or clear it here, or run setup again with the installer. See docs/customer/TROUBLESHOOTING.md, section RS-SAP-008.", "SYBASE_ASE_MEDIA")
	default:
		add("sybase_media", "SAP ASE installer", "missing",
			"Not supplied: only needed if you use Sybase. Download "+aseArchiveName+" from SAP with your licence and give it to setup (the platform cannot download it).", "SYBASE_ASE_MEDIA")
	}

	// SAP jConnect: supplied by the customer (from their SAP ASE / Open Client installation).
	repoJar := filepath.Join(env.repoRoot, jconnRepoPath)
	mavenJar := filepath.Join(env.home, jconnMavenPath)
	switch {
	case nonEmptyFile(repoJar):
		add("jconnect", "SAP jConnect (jconn42.jar)", "ok", "Found: "+jconnRepoPath, "")
	case nonEmptyFile(mavenJar):
		add("jconnect", "SAP jConnect (jconn42.jar)", "ok", "Registered with Maven: ~/"+jconnMavenPath, "")
	default:
		add("jconnect", "SAP jConnect (jconn42.jar)", "missing",
			"Not found: copy jconn42.jar from your SAP ASE / Open Client installation (jConnect-16_1/classes) to "+
				jconnRepoPath+". Needed by the Customer Orders app.", "")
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
	if env.secretExists == nil {
		add("app_customer_orders", "Customer Orders login", "warn", "Could not check.", "")
	} else if ok, err := env.secretExists("sybase", "runshore-app-credentials"); err != nil {
		add("app_customer_orders", "Customer Orders login", "warn",
			"Could not check: the cluster did not answer.", "")
	} else if ok {
		add("app_customer_orders", "Customer Orders login", "ok",
			"Login runshore_app; password in the Kubernetes Secret runshore-app-credentials (namespace sybase).", "")
	} else {
		add("app_customer_orders", "Customer Orders login", "warn",
			"Not created yet: Deploy Customer Orders (apps/sybase-java/deploy.sh) to create it.", "")
	}
	return items
}

func isPlaceholderValue(v string) bool {
	u := strings.ToUpper(strings.TrimSpace(v))
	return u == "" || strings.ContainsAny(u, "<>*") || strings.Contains(u, "REPLACE") ||
		strings.Contains(u, "CHANGE_ME") || strings.Contains(u, "CHANGEME") || strings.HasPrefix(u, "YOUR")
}

func nonEmptyFile(path string) bool {
	st, err := os.Stat(path)
	return err == nil && st.Mode().IsRegular() && st.Size() > 0
}

const aseArchiveName = "ASE_Suite.linuxamd64.tgz"

// resolveASEMedia (runshore-sap-media-v1): where the SAP ASE installer is -- one rule, the same as
// scripts/install/sap_media.sh resolve. A value ending .tgz / .tar.gz is the file itself; any other
// value is the folder that holds ASE_Suite.linuxamd64.tgz; ~/ is the home folder. No value: the
// default, software/sybase/media/ASE_Suite.linuxamd64.tgz in the repo (where setup puts it).
// fromSetting tells a setting that points nowhere apart from nothing supplied.
func resolveASEMedia(value, repoRoot, home string) (archive string, fromSetting bool) {
	v := strings.Trim(strings.TrimSpace(value), `"`)
	if v == "" || isPlaceholderValue(v) {
		return filepath.Join(repoRoot, "software", "sybase", "media", aseArchiveName), false
	}
	if strings.HasPrefix(v, "~/") && home != "" {
		v = filepath.Join(home, v[2:])
	}
	if strings.HasSuffix(v, ".tgz") || strings.HasSuffix(v, ".tar.gz") {
		return v, true
	}
	return filepath.Join(strings.TrimRight(v, "/"), aseArchiveName), true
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

// kubeSecretExists asks the current kubectl context, with a short time limit.
func kubeSecretExists(ns, name string) (bool, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "kubectl", "get", "secret", name, "-n", ns,
		"-o", "name", "--ignore-not-found").CombinedOutput()
	if err != nil {
		return false, err
	}
	return strings.TrimSpace(string(out)) != "", nil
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
		values := map[string]string{}
		if path, err := secretsEnvPath(); err == nil {
			if v, err := readSecretsEnv(path); err == nil {
				values = v
			}
		}
		c.JSON(http.StatusOK, gin.H{"items": buildSetupChecklist(checklistEnv{
			repoRoot:     repoRoot,
			home:         home,
			values:       values,
			settingIsSet: ai.SettingIsSet,
			secretExists: kubeSecretExists,
		})})
	})
}
