package routes

// admin_credential_extras.go -- what the ADMIN panel and the setup wizard
// need besides the registry itself (2026-10-09):
//   - where to find each value (shown under every field, in both places)
//   - which monitoring tool each credential belongs to, so the list can be
//     filtered by scope + database + tool (same rule everywhere)
// Kept beside credentialRegistry so one place describes every credential.

import "strings"

// credentialHelp: where a client finds each value. Every registry key has one
// (enforced by a test).
var credentialHelp = map[string]string{
	"WORKLOAD_MAX_MINUTES": "Minutes before every workload stops by itself (default 60, 0 = no limit). STATUS shows when it stops; FINISHED when the limit was reached.", // dbplat-workload-timer
	// runshore-inhouse-import-v2
	"INHOUSE_KUBE_CONTEXT":     "kubectl config get-contexts -o name lists the names. Leave empty for the local cluster; a cloud cluster works too (SAP ASE copies stay local).",
	"INHOUSE_MAX_RUNNING":      "Each running copy uses memory on the Inhouse cluster (MySQL and MongoDB up to 1 GiB, PostgreSQL 512 MiB, SAP ASE 2 GiB). Stop copies you are not using.",
	"INHOUSE_SPARE_GIB":        "Keeps the cluster healthy for everything else on it (observability tools, DEMO). When a copy is refused, Import shows the real free memory.",
	"INHOUSE_HEADROOM_PERCENT": "RunShore only advises: when a server does not fit, move to a cloud scope (Inhouse cluster) or ask your engineers to add storage.",
	"INHOUSE_AUTOSTOP_MINUTES": "Registered copies keep running (monitoring needs them). Start a stopped copy again in INHOUSE > Import.",
	"SYBASE_ASE_MEDIA":         "The folder that holds ASE_Suite.linuxamd64.tgz, or the full path to the file. Only needed for Sybase, and only if setup did not already put it in software/sybase/media. The platform cannot download it for you.",
	"ANTHROPIC_MODEL":          "Empty = claude-sonnet-5-5 (the default). To override, enter a Claude model name from docs.claude.com -> Models, for example claude-sonnet-5-5 (balanced), claude-opus-5-5 (most capable) or claude-haiku-5-5 (fastest). Your API key must have access to it.", // runshore-setup-checklist-v1, runshore-default-model-v1
	"ANTHROPIC_API_KEY":        "console.anthropic.com -> Settings -> API keys -> Create key (starts sk-ant-). Optional: only ASK AI needs it.",
	"NEW_RELIC_LICENSE_KEY":    "one.newrelic.com -> your name (bottom left) -> API keys -> copy the key of type INGEST - LICENSE.",
	"PMM_SERVER_TOKEN":         "Made automatically by PMM DEPLOY / VALIDATE (service account dbplat-platform) -- nothing to do. By hand: PMM web UI -> Administration -> Users and access -> Service accounts -> add an Admin service account -> Add service token.",
	"AWS_ACCESS_KEY_ID":        "AWS console -> IAM -> Users -> your user -> Security credentials -> Create access key (shown once, with the secret).",
	"AWS_SECRET_ACCESS_KEY":    "Shown once, together with the access key ID, when you create the access key in IAM.",
	"AWS_REGION":               "AWS region code, e.g. eu-west-2 (London), eu-west-1 (Ireland). Empty = your aws CLI region, else eu-west-2.",
	"AZURE_LOCATION":           "Azure region name in lowercase, e.g. uksouth (UK South), ukwest, westeurope. List: az account list-locations -o table. Empty = uksouth.",
	"GCP_REGION":               "Google Cloud region, e.g. europe-west2 (London), europe-west1 (Belgium). List: gcloud compute regions list. Empty = europe-west2.",
	"GCP_PROJECT":              "Google Cloud console -> project picker at the top -> the Project ID column (or: gcloud config get-value project).",
	"NEW_RELIC_ACCOUNT_ID":     "one.newrelic.com -> your name -> Administration -> Access management -> Accounts: the numeric account ID.",
	"NEW_RELIC_INSERT_KEY":     "one.newrelic.com -> your name -> API keys -> Insights insert keys -> create or copy an insert key.",
	// dbplat-nr-dashboards
	"NEW_RELIC_USER_API_KEY": "one.newrelic.com -> your name (bottom left) -> API keys -> Create a key -> Key type USER (starts NRAK-). Optional: only the dashboards need it.",
	"SPLUNK_ADMIN_PASSWORD":  "Choose a password (8+ characters) for the Splunk admin user the Docker deploy creates.",
	"SPLUNK_TERMS_ACCEPTED":  "Read the Splunk General Terms (https://www.splunk.com/en_us/legal/splunk-general-terms.html), then type yes. Only Splunk needs it.", // dbplat-splunk-terms
}

// SplunkLicenseHelp is shown wherever the Splunk licence file is requested.
const SplunkLicenseHelp = "splunk.com -> your account -> Licenses, or your Splunk contact."

// credentialTools: monitoring tool(s) a credential belongs to. Keys not listed
// here are infrastructure credentials and show for every tool.
var credentialTools = map[string][]string{
	"NEW_RELIC_LICENSE_KEY":  {"newrelic"},
	"NEW_RELIC_ACCOUNT_ID":   {"newrelic"},
	"NEW_RELIC_INSERT_KEY":   {"newrelic"},
	"NEW_RELIC_USER_API_KEY": {"newrelic"}, // dbplat-nr-dashboards
	"PMM_SERVER_TOKEN":       {"pmm"},
	"SPLUNK_ADMIN_PASSWORD":  {"splunk"},
	"SPLUNK_TERMS_ACCEPTED":  {"splunk"}, // dbplat-splunk-terms
}

var toolAliases = map[string]string{
	"pmm": "pmm", "perconamonitoringandmanagement": "pmm",
	"newrelic": "newrelic", "nr": "newrelic",
	"splunk":     "splunk",
	"cloudwatch": "cloudwatch", "awscloudwatch": "cloudwatch",
}

// canonicalTool maps any spelling ("New Relic", "new-relic", "PMM") to one name.
func canonicalTool(name string) string {
	n := strings.ToLower(strings.TrimSpace(name))
	key := strings.NewReplacer(" ", "", "-", "", "_", "").Replace(n)
	if c, ok := toolAliases[key]; ok {
		return c
	}
	return n
}

// credentialVisibleFull = credentialVisible (scope, database) + monitoring tool.
// An empty tool shows every tool's credentials (the panel's behaviour today).
func credentialVisibleFull(def credentialDef, scope, database, tool string) bool {
	if !credentialVisible(def, scope, database) {
		return false
	}
	tools := credentialTools[def.Key]
	if tool == "" || len(tools) == 0 {
		return true
	}
	return scopeApplies(tools, canonicalTool(tool))
}
