package routes

import (
	"bufio"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

// credentialDef describes one client-provided credential this platform
// cannot generate itself (see registration_status.go and its siblings
// for the much larger set of credentials the platform DOES generate
// automatically -- HEC tokens, monitoring-user passwords, PMM admin
// password -- none of those belong here).
type credentialDef struct {
	Key         string // env var name, e.g. "AWS_ACCESS_KEY_ID"
	Label       string // human-readable, shown in the UI
	Description string
	Scopes      []string // infra scopes this is relevant to; nil/empty = all scopes
	Databases   []string // databases this is relevant to; nil/empty = all databases
	Secret      bool     // if true, never echo the stored value back to the client
}

// credentialGroup lets related fields (e.g. an AWS key pair) be
// validated together, since AWS_ACCESS_KEY_ID alone can't be checked
// against AWS without its paired secret.
type credentialGroup struct {
	Name        string
	Keys        []string
	Scopes      []string
	validateAll func(values map[string]string) (bool, string)
}

var credentialRegistry = []credentialDef{
	{
		Key:         "NEW_RELIC_LICENSE_KEY",
		Label:       "New Relic License Key",
		Description: "Sends monitoring data to your New Relic account. Used on every scope.",
		Scopes:      nil, // all scopes
		Secret:      true,
	},
	{
		Key:         "PMM_SERVER_TOKEN",
		Label:       "PMM Server Token",
		Description: "Lets the platform register your databases with PMM. Used for MySQL, PostgreSQL and MongoDB (PMM is not available for Sybase).",
		Scopes:      nil,
		Databases:   []string{"mysql", "postgres", "mongodb"},
		Secret:      true,
	},
	{
		Key:         "AWS_ACCESS_KEY_ID",
		Label:       "AWS Access Key ID",
		Description: "Your own AWS deploy key: the platform deploys and destroys with it. Database backup keys are created by the platform itself.",
		Scopes:      []string{"aws"},
		Secret:      false,
	},
	{
		Key:         "AWS_SECRET_ACCESS_KEY",
		Label:       "AWS Secret Access Key",
		Description: "The secret that goes with the access key ID above.",
		Scopes:      []string{"aws"},
		Secret:      true,
	},
	{
		Key:         "AWS_REGION",
		Label:       "AWS Region",
		Description: "The AWS region the platform deploys into. Change it only while AWS is destroyed.",
		Scopes:      []string{"aws"},
		Secret:      false,
	},
	{
		Key:         "AZURE_LOCATION",
		Label:       "Azure Region",
		Description: "The Azure region (location) the platform deploys into. Change it only while Azure is destroyed.",
		Scopes:      []string{"azure"},
		Secret:      false,
	},
	{
		Key:         "GCP_PROJECT",
		Label:       "GCP Project ID",
		Description: "The Google Cloud project the platform deploys into.",
		Scopes:      []string{"gcp"},
		Secret:      false,
	},
	{
		Key:         "GCP_REGION",
		Label:       "GCP Region",
		Description: "The Google Cloud region the platform deploys into. Change it only while GCP is destroyed.",
		Scopes:      []string{"gcp"},
		Secret:      false,
	},
	{
		Key:         "NEW_RELIC_ACCOUNT_ID",
		Label:       "New Relic Account ID",
		Description: "Needed for Sybase monitoring in New Relic.",
		Scopes:      nil,
		Databases:   []string{"sybase"},
		Secret:      false,
	},
	{
		Key:         "NEW_RELIC_INSERT_KEY",
		Label:       "New Relic Insert Key",
		Description: "Needed with the account ID above for Sybase monitoring in New Relic.",
		Scopes:      nil,
		Databases:   []string{"sybase"},
		Secret:      true,
	},
	{
		// dbplat-nr-dashboards: lets New Relic DEPLOY create the workload dashboards
		Key:         "NEW_RELIC_USER_API_KEY",
		Label:       "New Relic User API Key",
		Description: "Optional. Lets the platform create the New Relic dashboards (one per database) and link them in CONNECTION INFO. Used on every scope.",
		Scopes:      nil,
		Secret:      true,
	},
	{
		Key:         "SPLUNK_ADMIN_PASSWORD",
		Label:       "Splunk Admin Password",
		Description: "The Splunk admin password for Docker deploys. On Kubernetes, Splunk creates its own.",
		Scopes:      []string{"docker"},
		Secret:      true,
	},
	{ // dbplat-splunk-terms
		Key:         "SPLUNK_TERMS_ACCEPTED",
		Label:       "Splunk terms accepted",
		Description: "Splunk is Splunk's software: read the Splunk General Terms (https://www.splunk.com/en_us/legal/splunk-general-terms.html) and type yes to accept them. Splunk DEPLOY works only after this; RunShore never accepts the terms for you.",
		Scopes:      nil,
		Secret:      false,
	},
	{
		Key:         "SYBASE_ASE_MEDIA",
		Label:       "SAP ASE Installer Folder",
		Description: "Sybase is SAP software, so the platform builds its Sybase image from your own SAP installer the first time you deploy Sybase. Setup puts it in software/sybase/media for you; set this only if you keep it elsewhere: the folder that holds ASE_Suite.linuxamd64.tgz, or the full path to the file (download it from SAP with your licence; see docs/sybase-image.md).",
		Scopes:      nil,
		Databases:   []string{"sybase"},
		Secret:      false,
	},
	{
		Key:         "ANTHROPIC_API_KEY",
		Label:       "Anthropic API Key (ASK AI)",
		Description: "Lets ASK AI answer questions about the platform. Optional: everything else works without it.",
		Scopes:      nil,
		Secret:      true,
	},
	{ // runshore-setup-checklist-v1, runshore-default-model-v1: empty = claude-sonnet-5-5
		Key:         "ANTHROPIC_MODEL",
		Label:       "Anthropic Model (ASK AI)",
		Description: "The Claude model ASK AI uses. Empty = claude-sonnet-5-5 (the default); enter another Claude model to override it. Takes effect on the next question.",
		Scopes:      nil,
		Secret:      false,
	},
	{ // dbplat-workload-timer
		Key:         "WORKLOAD_MAX_MINUTES",
		Label:       "Workload time limit (minutes)",
		Description: "Every workload (all databases, every scope) stops by itself after this many minutes, so it never fills the disk. Empty = 60; 0 = no limit.",
		Scopes:      nil,
		Secret:      false,
	},
	// runshore-inhouse-import-v2: where Inhouse copies run and how many (empty = default)
	{
		Key:         "INHOUSE_KUBE_CONTEXT",
		Label:       "Inhouse cluster (kube context)",
		Description: "The Kubernetes context every Inhouse copy is created in. Empty = the local Kubernetes context (minikube on macOS, k3s on Linux).",
		Scopes:      nil,
		Secret:      false,
	},
	{
		Key:         "INHOUSE_MAX_RUNNING",
		Label:       "Inhouse copies running at most",
		Description: "How many Inhouse copies may run at the same time on the Inhouse cluster (stopped copies do not count). Empty = 2.",
		Scopes:      nil,
		Secret:      false,
	},
	{
		Key:         "INHOUSE_SPARE_GIB",
		Label:       "Memory kept spare on the node (GiB)",
		Description: "An Inhouse copy starts only if this much memory stays free on the node after the copy's own limit. Empty = 2.",
		Scopes:      nil,
		Secret:      false,
	},
	{ // runshore-inhouse-v3a
		Key:         "INHOUSE_HEADROOM_PERCENT",
		Label:       "Inhouse storage headroom (%)",
		Description: "A server's plan adds this much room above the expected data, and the node must keep this much free beyond the volume; with less, Inhouse stops and advises. Empty = 30.",
		Scopes:      nil,
		Secret:      false,
	},
	{
		Key:         "INHOUSE_AUTOSTOP_MINUTES",
		Label:       "Inhouse auto-stop (minutes)",
		Description: "A copy not registered with any observability tool stops by itself after this many minutes (its data is kept). Empty = 120; 0 = never.",
		Scopes:      nil,
		Secret:      false,
	},
}

// credentialGroups pairs fields that must be validated together. Only
// AWS has a real, standard live-validation path available right now
// (aws sts get-caller-identity) -- everything else falls back to
// format/presence checks in validateSingle below, honestly, rather
// than pretending an untested API integration exists.
var credentialGroups = []credentialGroup{
	{
		Name:   "aws",
		Keys:   []string{"AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY"},
		Scopes: []string{"aws"},
		validateAll: func(values map[string]string) (bool, string) {
			cmd := exec.Command("aws", "sts", "get-caller-identity")
			cmd.Env = append(os.Environ(),
				"AWS_ACCESS_KEY_ID="+values["AWS_ACCESS_KEY_ID"],
				"AWS_SECRET_ACCESS_KEY="+values["AWS_SECRET_ACCESS_KEY"],
			)
			output, err := cmd.CombinedOutput()
			if err != nil {
				return false, "AWS rejected these credentials: " + strings.TrimSpace(string(output))
			}
			return true, "AWS credentials verified live via sts get-caller-identity"
		},
	},
}

// ---- dbplat-admin-pair-rotation -------------------------------------------
// pendingGroupValues holds a group member that failed its live check against
// the OLD stored partner, until the partner's new value arrives. Memory only:
// never written to secrets.env, never returned by the API, cleared on success
// (and lost on a backend restart, which only means re-entering it).
var (
	pendingGroupMu     sync.Mutex
	pendingGroupValues = map[string]map[string]string{}
)

type groupSaveResult struct {
	OK      bool              // save Commit
	Commit  map[string]string // values to write (one key, or the whole pair)
	Pending bool              // value held for its partner (not saved)
	Reason  string
}

func groupLabel(key string) string {
	for _, d := range credentialRegistry {
		if d.Key == key {
			return d.Label
		}
	}
	return key
}

// resolveGroupSave decides how one member of a validated group is saved.
func resolveGroupSave(group credentialGroup, current map[string]string, key, value string) groupSaveResult {
	pendingGroupMu.Lock()
	defer pendingGroupMu.Unlock()

	merged := map[string]string{}
	for k, v := range current {
		merged[k] = v
	}
	merged[key] = value

	allPresent := true
	for _, k := range group.Keys {
		if strings.TrimSpace(merged[k]) == "" {
			allPresent = false
			break
		}
	}
	if !allPresent {
		// First-time entry: format check now, live check once the pair is complete.
		if ok, reason := validateSingle(key, value); !ok {
			return groupSaveResult{Reason: reason}
		}
		return groupSaveResult{OK: true, Commit: map[string]string{key: value},
			Reason: "saved (format-checked only -- live check runs once its paired credential is also set)"}
	}

	// 1. With the stored partner(s) -- the normal single-field update.
	ok, reason := group.validateAll(merged)
	if ok {
		delete(pendingGroupValues, group.Name)
		return groupSaveResult{OK: true, Commit: map[string]string{key: value}, Reason: reason}
	}

	// 2. With a pending new partner -- the second half of a rotation.
	if held := pendingGroupValues[group.Name]; len(held) > 0 {
		pair := map[string]string{}
		for k, v := range merged {
			pair[k] = v
		}
		usedHeld := false
		for k, v := range held {
			if k != key {
				pair[k] = v
				usedHeld = true
			}
		}
		if usedHeld {
			if ok2, reason2 := group.validateAll(pair); ok2 {
				commit := map[string]string{}
				for _, k := range group.Keys {
					commit[k] = pair[k]
				}
				delete(pendingGroupValues, group.Name)
				return groupSaveResult{OK: true, Commit: commit, Reason: reason2 + " (new pair saved together)"}
			}
		}
	}

	// 3. Hold it until its partner's new value arrives.
	if pendingGroupValues[group.Name] == nil {
		pendingGroupValues[group.Name] = map[string]string{}
	}
	pendingGroupValues[group.Name][key] = value
	var others []string
	for _, k := range group.Keys {
		if k != key {
			others = append(others, groupLabel(k))
		}
	}
	return groupSaveResult{Pending: true, Reason: reason +
		" -- not saved. If you are changing both (key rotation), now save the new " + strings.Join(others, " and ") +
		": the new pair is then checked together and both are saved."}
}

func secretsEnvPath() (string, error) {
	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		return "", err
	}
	return filepath.Join(repoRoot, "shared", "secrets", "runtime", "secrets.env"), nil
}

// readSecretsEnv parses the current secrets.env into a map, keeping
// only the LAST value for any duplicated key -- matching the same
// silent-last-wins behavior a real `source secrets.env` already has
// today, so reading this file doesn't change what's effectively live.
func readSecretsEnv(path string) (map[string]string, error) {
	values := map[string]string{}

	file, err := os.Open(path)
	if err != nil {
		if os.IsNotExist(err) {
			return values, nil
		}
		return nil, err
	}
	defer file.Close()

	re := regexp.MustCompile(`^([A-Za-z_][A-Za-z0-9_]*)=(.*)$`)

	scanner := bufio.NewScanner(file)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		if m := re.FindStringSubmatch(line); m != nil {
			values[m[1]] = m[2]
		}
	}

	return values, scanner.Err()
}

// writeSecretsEnv replaces the file with one clean line per key,
// sorted for stable diffs, no duplicates, no accumulated comment
// history. This is the actual fix for the append-only duplication
// problem confirmed in this file (multiple AWS_ACCESS_KEY_ID entries
// from different dates) -- every existing consumer script sources this
// same path unchanged, so this is a drop-in replacement, not a new
// format they need to be updated for.
func writeSecretsEnv(path string, values map[string]string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}

	keys := make([]string, 0, len(values))
	for k := range values {
		keys = append(keys, k)
	}
	sort.Strings(keys)

	var b strings.Builder
	b.WriteString("# Managed by the Admin credentials UI -- do not hand-edit.\n")
	b.WriteString("# This file is gitignored -- never commit it.\n")
	for _, k := range keys {
		fmt.Fprintf(&b, "%s=%s\n", k, values[k])
	}

	if err := os.WriteFile(path, []byte(b.String()), 0o600); err != nil {
		return err
	}
	return os.Chmod(path, 0o600) // WriteFile keeps an existing file's mode
}

func scopeApplies(defScopes []string, scope string) bool {
	if len(defScopes) == 0 {
		return true // relevant to every scope
	}
	for _, s := range defScopes {
		if s == scope {
			return true
		}
	}
	return false
}

func validateSingle(key, value string) (bool, string) {
	if strings.TrimSpace(value) == "" {
		return false, "value is empty"
	}
	if ok, reason := checkStorableValue(strings.TrimSpace(value)); !ok { // dbplat-admin-safe-values
		return false, reason
	}
	// Soft, honest format checks only -- no live API call exists (or
	// has been tested against a real account) for these yet. Real
	// live validation, once each is genuinely tested, should replace
	// these individually the same way the AWS group above already
	// does it for real.
	if ok, reason, checked := checkValueFormat(key, value); checked && !ok {
		return false, reason
	}
	switch key {
	case "SPLUNK_TERMS_ACCEPTED": // dbplat-splunk-terms
		if !strings.EqualFold(strings.TrimSpace(value), "yes") {
			return false, "type yes to accept the Splunk General Terms (Splunk DEPLOY stays blocked until then)"
		}
		return true, "Splunk terms accepted"
	case "WORKLOAD_MAX_MINUTES": // dbplat-workload-timer
		if !isMinutes(value) {
			return false, "a whole number of minutes from 0 (no limit) to 1440 (24 h)"
		}
		return true, "workload time limit set"
	case "INHOUSE_KUBE_CONTEXT": // runshore-inhouse-import-v2
		if !inhouseContextRe.MatchString(strings.TrimSpace(value)) {
			return false, "a kube context name as kubectl config get-contexts shows it (letters, digits and . _ - : / @)"
		}
		return true, "Inhouse cluster set (used by the next import)"
	case "INHOUSE_MAX_RUNNING":
		if !isWholeIn(value, 1, 10) {
			return false, "a whole number from 1 to 10"
		}
		return true, "Inhouse copy limit set"
	case "INHOUSE_SPARE_GIB":
		if !isWholeIn(value, 0, 32) {
			return false, "a whole number of GiB from 0 to 32"
		}
		return true, "spare memory set"
	case "INHOUSE_HEADROOM_PERCENT": // runshore-inhouse-v3a
		if !isWholeIn(value, 0, 90) {
			return false, "a whole number of percent from 0 to 90"
		}
		return true, "Inhouse storage headroom set"
	case "INHOUSE_AUTOSTOP_MINUTES":
		if !isMinutes(value) {
			return false, "a whole number of minutes from 0 (never) to 1440 (24 h)"
		}
		return true, "Inhouse auto-stop set"
	case "NEW_RELIC_INSERT_KEY": // runshore-nr-insert-key-type
		if strings.HasPrefix(strings.TrimSpace(value), "NRAK-") {
			return false, "this is a New Relic User API key (NRAK-); this field needs an insert key (NRII-): one.newrelic.com -> API keys -> Insights insert keys"
		}
	case "NEW_RELIC_LICENSE_KEY":
		if len(value) < 20 {
			return false, "doesn't look like a real New Relic license key (too short)"
		}
	case "SYBASE_ASE_MEDIA": // runshore-sap-media-v1: the same rule as setup and the image build
		home, _ := os.UserHomeDir()
		archive, _ := resolveASEMedia(value, "", home)
		if !nonEmptyFile(archive) {
			return false, "no SAP ASE installer at " + archive + " (on the machine running the platform). Enter the folder that holds " + aseArchiveName + ", or the full path to the file."
		}
		return true, "SAP ASE installer found: " + archive
	case "NEW_RELIC_USER_API_KEY": // dbplat-nr-dashboards
		if !strings.HasPrefix(value, "NRAK-") {
			return false, "doesn't look like a New Relic User API key (it starts with NRAK-)"
		}
	case "PMM_SERVER_TOKEN":
		if len(value) < 10 {
			return false, "doesn't look like a real PMM server token (too short)"
		}
	}
	return true, "format looks valid (not live-verified)"
}

// RegisterAdminCredentials registers the client-provided-credential
// admin endpoints. Deliberately separate from the built-in
// automatically-generated secrets covered elsewhere in this codebase
// (HEC tokens, monitoring-user passwords, PMM admin password) -- this
// covers only the credentials that genuinely have to come from the
// client, per this session's own audit of shared/secrets/runtime/secrets.env.
func RegisterAdminCredentials(r *gin.Engine) {
	admin := r.Group("/api/v1/admin/credentials")

	// GET /api/v1/admin/credentials?scope=aws
	// Lists every credential relevant to the given scope, with whether
	// it's currently configured -- never returns the actual value for
	// anything marked Secret.
	admin.GET("", func(c *gin.Context) {
		scope := strings.ToLower(c.Query("scope"))
		database := canonicalDatabase(c.Query("database")) // every spelling of every database
		tool := c.Query("tool")                            // monitoring tool filter: admin_credential_extras.go

		path, err := secretsEnvPath()
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
			return
		}

		current, err := readSecretsEnv(path)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
			return
		}

		type item struct {
			Key         string `json:"key"`
			Label       string `json:"label"`
			Description string `json:"description"`
			Configured  bool   `json:"configured"`
			Value       string `json:"value,omitempty"`
			// 2026-10-09: guidance and metadata for the panel and the setup wizard
			Help      string   `json:"help,omitempty"`
			Secret    bool     `json:"secret"`
			Scopes    []string `json:"scopes,omitempty"`
			Databases []string `json:"databases,omitempty"`
			Tools     []string `json:"tools,omitempty"`
		}

		var items []item
		for _, def := range credentialRegistry {
			if !credentialVisibleFull(def, scope, database, tool) {
				continue
			}
			val, ok := current[def.Key]
			it := item{
				Key:         def.Key,
				Label:       def.Label,
				Description: def.Description,
				Configured:  ok && strings.TrimSpace(val) != "",
				Help:        credentialHelp[def.Key],
				Secret:      def.Secret,
				Scopes:      def.Scopes,
				Databases:   def.Databases,
				Tools:       credentialTools[def.Key],
			}
			if !def.Secret && it.Configured {
				it.Value = val
			}
			items = append(items, it)
		}

		c.JSON(http.StatusOK, gin.H{
			"scope":               scope,
			"credentials":         items,
			"splunk_license_help": SplunkLicenseHelp,
			"splunk_license_file": splunkLicenseFileInfo(),
		})
	})

	// POST /api/v1/admin/credentials
	// Body: {"key": "AWS_ACCESS_KEY_ID", "value": "..."}
	// Validates (live where a real check exists, format-only
	// otherwise) and, on success, writes the value into a clean,
	// deduplicated secrets.env -- the same path every existing
	// consumer script already sources.
	admin.POST("", func(c *gin.Context) {
		var body struct {
			Key   string `json:"key"`
			Value string `json:"value"`
		}
		if err := c.ShouldBindJSON(&body); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "error": "invalid request body"})
			return
		}

		var def *credentialDef
		for i := range credentialRegistry {
			if credentialRegistry[i].Key == body.Key {
				def = &credentialRegistry[i]
				break
			}
		}
		if def == nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "error": "unknown credential key: " + body.Key})
			return
		}

		// dbplat-admin-safe-values: spaces and line breaks pasted around the
		// value are dropped; a value secrets.env cannot hold is refused before
		// anything (the AWS live check included) runs or is saved.
		body.Value = strings.TrimSpace(body.Value)
		if body.Value == "" {
			c.JSON(http.StatusOK, gin.H{"success": false, "reason": "value is empty"})
			return
		}
		if ok, reason := checkStorableValue(body.Value); !ok {
			c.JSON(http.StatusOK, gin.H{"success": false, "reason": reason})
			return
		}

		path, err := secretsEnvPath()
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"success": false, "error": err.Error()})
			return
		}

		current, err := readSecretsEnv(path)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"success": false, "error": err.Error()})
			return
		}

		// If this key belongs to a group (currently just AWS), only
		// run the group's live check once BOTH members are present --
		// a lone AWS_ACCESS_KEY_ID can't be validated against AWS
		// without its paired secret.
		// dbplat-admin-pair-rotation: when BOTH members change (a key
		// rotation), each new value fails against the OLD stored partner.
		// resolveGroupSave then holds it as pending (memory only, never
		// written) and checks the new pair together once its partner arrives.
		for _, group := range credentialGroups {
			isMember := false
			for _, k := range group.Keys {
				if k == body.Key {
					isMember = true
					break
				}
			}
			if !isMember {
				continue
			}

			res := resolveGroupSave(group, current, body.Key, body.Value)
			if !res.OK {
				c.JSON(http.StatusOK, gin.H{"success": false, "pending": res.Pending, "reason": res.Reason})
				return
			}
			for k, v := range res.Commit {
				current[k] = v
			}
			if err := writeSecretsEnv(path, current); err != nil {
				c.JSON(http.StatusInternalServerError, gin.H{"success": false, "error": err.Error()})
				return
			}
			c.JSON(http.StatusOK, gin.H{"success": true, "reason": res.Reason})
			return
		}

		// Not part of any group -- single-field validation.
		ok, reason := validateSingle(body.Key, body.Value)
		if !ok {
			c.JSON(http.StatusOK, gin.H{"success": false, "reason": reason})
			return
		}

		current[body.Key] = body.Value
		if err := writeSecretsEnv(path, current); err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"success": false, "error": err.Error()})
			return
		}

		c.JSON(http.StatusOK, gin.H{"success": true, "reason": reason})
	})

	// POST /api/v1/admin/credentials/splunk-license
	// multipart/form-data, field name "file". Genuinely different shape
	// from every other credential above: a real Enterprise license
	// file, not a KEY=VALUE secret. Writes directly to the exact path
	// observability/splunk/deploy/kubernetes/deploy.sh already reads
	// (SPLUNK_LICENSE_FILE, defaulting to
	// shared/secrets/runtime/splunk_enterprise.lic) -- confirmed live
	// this session: when present, deploy.sh mounts it and uses it;
	// when absent, it falls back to the Splunk Operator's default
	// 60-day Enterprise Trial. This endpoint requires no changes to
	// deploy.sh at all -- it's just a UI-driven way to place the file
	// that script already knows how to find.
	admin.POST("/splunk-license", func(c *gin.Context) {
		fileHeader, err := c.FormFile("file")
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"success": false, "error": "no file provided (expected form field \"file\")"})
			return
		}

		repoRoot, err := execution.RepositoryRoot()
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"success": false, "error": err.Error()})
			return
		}

		destPath := filepath.Join(repoRoot, "shared", "secrets", "runtime", "splunk_enterprise.lic")

		if err := os.MkdirAll(filepath.Dir(destPath), 0o700); err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"success": false, "error": err.Error()})
			return
		}

		// V1 fix: validate (Splunk licence XML, <= 1 MB), write atomically
		// with mode 600 and keep the previous licence -- see admin_splunk_license.go.
		if status, err := storeSplunkLicense(fileHeader, destPath); err != nil {
			c.JSON(status, gin.H{"success": false, "error": err.Error()})
			return
		}

		c.JSON(http.StatusOK, gin.H{
			"success": true,
			"reason":  "License file saved -- the next Splunk deploy will use it instead of the default trial license",
		})
	})

	// GET /api/v1/admin/credentials/splunk-license-status
	// Reports whether the currently-DEPLOYED Splunk instance is on the
	// default trial license and how many days remain, by querying its
	// own management REST API (/services/licenser/licenses) live --
	// not by checking whether a license file was ever uploaded, since
	// that only tells you what will be used on the NEXT deploy, not
	// what the currently-running instance actually has active.
	//
	// Mirrors deploy.sh's own discover_splunk_admin_secret() exactly:
	// find the running Splunk pod, then try every Secret in the
	// splunk namespace as a candidate admin password, confirming each
	// live against the pod's own management port -- this repo's own
	// history (see deploy.sh's comments) found that a fixed/guessed
	// secret name goes stale across Splunk reinstalls, so this
	// doesn't hardcode one either.
	//
	// NOTE: not yet verified against a live Splunk instance (no
	// running cluster available while writing this) -- the discovery
	// portion is copied faithfully from deploy.sh's already-proven
	// logic, but the /services/licenser/licenses response parsing
	// below is built from Splunk's documented REST API shape, not a
	// live-confirmed response. Verify the parsed fields against a
	// real deploy before relying on this.
	admin.GET("/splunk-license-status", func(c *gin.Context) {
		const namespace = "splunk"
		const standaloneName = "s1"

		podOutput, err := exec.Command(
			"kubectl", "get", "pods",
			"-n", namespace,
			// FIX: confirmed live the real label is
			// "splunk-<name>-standalone", not "splunk-<name>" -- both
			// this and deploy.sh's own original query had this wrong;
			// its fallback tier below was silently saving it every
			// time. Corrected to the real value while keeping the
			// fallback as the safety net it was clearly already
			// needed for.
			"-l", "app.kubernetes.io/instance=splunk-"+standaloneName+"-standalone",
			"-o", `jsonpath={.items[?(@.status.phase=="Running")].metadata.name}`,
		).CombinedOutput()

		pod := strings.Fields(strings.TrimSpace(string(podOutput)))
		var podName string
		if err == nil && len(pod) > 0 {
			podName = pod[0]
		}

		// FIX: the label-selector query above doesn't always match --
		// confirmed live (splunk-s1-standalone-0 running but not found
		// by it). deploy.sh's own discover_splunk_admin_secret() has
		// exactly this same two-tier fallback already, for the same
		// reason -- porting it fully instead of the simplified
		// single-tier version this originally shipped with.
		if podName == "" {
			var fallbackErr error
			var fallbackOutput []byte
			fallbackOutput, fallbackErr = exec.Command(
				"kubectl", "get", "pods",
				"-n", namespace,
				"--field-selector=status.phase=Running",
				"-o", "name",
			).CombinedOutput()

			if fallbackErr == nil {
				for _, line := range strings.Split(string(fallbackOutput), "\n") {
					line = strings.TrimSpace(line)
					if strings.Contains(line, "splunk-") {
						podName = strings.TrimPrefix(line, "pod/")
						break
					}
				}
			}

			if podName == "" {
				if status, found := dockerSplunkLicenseStatus(); found {
					c.JSON(http.StatusOK, status)
					return
				}
				c.JSON(http.StatusOK, gin.H{
					"available": false,
					"reason":    "not deployed",
				})
				return
			}
		}

		secretsOutput, err := exec.Command(
			"kubectl", "get", "secrets",
			"-n", namespace,
			"-o", `jsonpath={range .items[*]}{.metadata.name}{"\n"}{end}`,
		).CombinedOutput()
		if err != nil {
			c.JSON(http.StatusOK, gin.H{
				"available": false,
				"reason":    "its settings could not be read",
			})
			return
		}

		var workingPassword string
		for _, candidate := range strings.Split(string(secretsOutput), "\n") {
			candidate = strings.TrimSpace(candidate)
			if candidate == "" {
				continue
			}

			pwOutput, err := exec.Command(
				"kubectl", "get", "secret", candidate,
				"-n", namespace,
				"-o", "jsonpath={.data.password}",
			).CombinedOutput()
			if err != nil {
				continue
			}

			decoded, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(pwOutput)))
			if err != nil || len(decoded) == 0 {
				continue
			}
			password := string(decoded)

			testCmd := exec.Command(
				"kubectl", "exec",
				"-n", namespace,
				podName, "--",
				"env", "TEST_PASSWORD="+password,
				"sh", "-c",
				`curl -sk -o /dev/null -w "%{http_code}" -u "admin:${TEST_PASSWORD}" https://127.0.0.1:8089/services/server/info?output_mode=json`,
			)
			statusOutput, _ := testCmd.CombinedOutput()

			if strings.TrimSpace(string(statusOutput)) == "200" {
				workingPassword = password
				break
			}
		}

		if workingPassword == "" {
			c.JSON(http.StatusOK, gin.H{
				"available": false,
				"reason":    "could not sign in to check the licence",
			})
			return
		}

		licenseCmd := exec.Command(
			"kubectl", "exec",
			"-n", namespace,
			podName, "--",
			"env", "TEST_PASSWORD="+workingPassword,
			"sh", "-c",
			`curl -sk -u "admin:${TEST_PASSWORD}" "https://127.0.0.1:8089/services/licenser/licenses?output_mode=json"`,
		)
		licenseOutput, err := licenseCmd.CombinedOutput()
		if err != nil {
			c.JSON(http.StatusOK, gin.H{
				"available": false,
				"reason":    "did not answer the licence check",
			})
			return
		}

		var parsed struct {
			Entry []struct {
				Content struct {
					Label          string `json:"label"`
					ExpirationTime int64  `json:"expiration_time"`
					Type           string `json:"type"`
				} `json:"content"`
			} `json:"entry"`
		}

		if err := json.Unmarshal(licenseOutput, &parsed); err != nil || len(parsed.Entry) == 0 {
			c.JSON(http.StatusOK, gin.H{
				"available": false,
				"reason":    "licence details could not be read",
			})
			return
		}

		type licenseInfo struct {
			Label          string `json:"label"`
			Type           string `json:"type"`
			ExpiresAt      string `json:"expires_at,omitempty"`
			DaysRemaining  *int   `json:"days_remaining,omitempty"`
			IsTrialLicense bool   `json:"is_trial_license"`
		}

		var licenses []licenseInfo
		for _, e := range parsed.Entry {
			info := licenseInfo{
				Label: e.Content.Label,
				Type:  e.Content.Type,
			}
			if e.Content.ExpirationTime > 0 {
				expiry := time.Unix(e.Content.ExpirationTime, 0)
				info.ExpiresAt = expiry.Format("2006-01-02")
				days := int(time.Until(expiry).Hours() / 24)
				info.DaysRemaining = &days
			}
			labelLower := strings.ToLower(e.Content.Label)
			info.IsTrialLicense = strings.Contains(labelLower, "trial") || strings.Contains(labelLower, "free")
			licenses = append(licenses, info)
		}

		c.JSON(http.StatusOK, gin.H{
			"available": true,
			"licenses":  licenses,
		})
	})
}

// isMinutes: 0..1440 whole minutes (dbplat-workload-timer)
func isMinutes(v string) bool {
	v = strings.TrimSpace(v)
	if v == "" || len(v) > 4 {
		return false
	}
	n := 0
	for _, r := range v {
		if r < '0' || r > '9' {
			return false
		}
		n = n*10 + int(r-'0')
	}
	return n <= 1440
}

// runshore-inhouse-import-v2: the Inhouse settings' checks
var inhouseContextRe = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._:/@-]{0,250}$`)

// isWholeIn: a whole number from lo to hi.
func isWholeIn(v string, lo, hi int) bool {
	v = strings.TrimSpace(v)
	if v == "" || len(v) > 4 {
		return false
	}
	n := 0
	for _, r := range v {
		if r < '0' || r > '9' {
			return false
		}
		n = n*10 + int(r-'0')
	}
	return n >= lo && n <= hi
}
