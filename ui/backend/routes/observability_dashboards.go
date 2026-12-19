package routes

// observability_dashboards.go (dbplat-workload-dashboards) -- dashboard links in
// CONNECTION INFO, the same way for every monitoring tool and every scope.
//
// Each tool's installer records what it installed in
// runtime/state/<tool>/dashboards.json:
//
//	{"tool":"splunk","dashboards":[{"database":"mysql","title":"Workload - MySQL",
//	  "path":"/en-US/app/search/dbplat_workload_mysql"}, {"database":"*", ...}]}
//
// "database" "*" = all databases; "path" is joined to the tool's Web UI address,
// "url" (absolute) is used as is; "note" explains a missing one (PMM + Sybase).
// Only the deployed databases' dashboards are shown, plus the "*" ones.

import (
	"encoding/json"
	"net/url"
	"os"
	"path/filepath"
	"strings"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

type dashboardRecord struct {
	Database string `json:"database"`
	Title    string `json:"title"`
	Path     string `json:"path"`
	URL      string `json:"url"`
	Note     string `json:"note"`
	Kind     string `json:"kind"` // "" = workload dashboard; see dashboardKinds
}

// dashboardStateRoot is replaced in tests.
var dashboardStateRoot = execution.RepositoryRoot

// dbplat-dashboard-kinds: every kind an installer records, in this order for each database.
// Before 14 Nov only "" and "assessment" were listed, so New Relic's Platform Overview (kind
// "overview") never appeared in CONNECTION INFO, and the K8s - <DB> Database Observability
// dashboards (kind "observability") would not have either.
var dashboardKinds = []string{"", "observability", "assessment", "overview"}

var dashboardKindWords = map[string]string{
	"": "Dashboard", "observability": "Observability", "assessment": "Assessment", "overview": "Overview",
}

var dashboardDatabaseNames = map[string]string{
	"mysql": "MySQL", "postgres": "PostgreSQL", "mongodb": "MongoDB", "sybase": "Sybase",
}

func readDashboardRecords(tool string) []dashboardRecord {
	root, err := dashboardStateRoot()
	if err != nil {
		return nil
	}
	raw, err := os.ReadFile(filepath.Join(root, "runtime", "state", tool, "dashboards.json"))
	if err != nil {
		return nil
	}
	var doc struct {
		Dashboards []dashboardRecord `json:"dashboards"`
	}
	if json.Unmarshal(raw, &doc) != nil {
		return nil
	}
	return doc.Dashboards
}

// webBase returns scheme://host[:port] of a Web UI address ("" if none).
func webBase(webUI string) string {
	u, err := url.Parse(strings.TrimSpace(webUI))
	if err != nil || u.Scheme == "" || u.Host == "" {
		return ""
	}
	return u.Scheme + "://" + u.Host
}

func toolWebUI(info gin.H) string {
	if s, ok := info["webUI"].(string); ok && s != "" {
		return s
	}
	if env, ok := info["env"].(map[string]string); ok {
		return env["Web UI"]
	}
	return ""
}

// dashboardLinks builds the rows for one tool: deployed databases first
// (in the order MySQL, PostgreSQL, MongoDB, Sybase), then "all databases".
func dashboardLinks(records []dashboardRecord, webUI string, deployed map[string]bool) []gin.H {
	base := webBase(webUI)
	order := []string{"mysql", "postgres", "mongodb", "sybase", "*"}
	links := []gin.H{}
	for _, db := range order {
		if db != "*" && !deployed[db] {
			continue
		}
		for _, kind := range dashboardKinds {
			for _, r := range records {
				if r.Database != db || r.Kind != kind {
					continue
				}
				word := dashboardKindWords[kind]
				label := word + " (all databases)"
				if db != "*" {
					label = word + " (" + dashboardDatabaseNames[db] + ")"
				}
				link := r.URL
				if link == "" && r.Path != "" && base != "" {
					link = base + r.Path
				}
				row := gin.H{"label": label, "title": r.Title}
				if link != "" {
					row["url"] = link
				}
				if r.Note != "" {
					row["note"] = r.Note
				}
				if link == "" && r.Note == "" {
					continue
				}
				links = append(links, row)
			}
		}
	}
	return links
}

// attachDashboards adds "dashboards" to every discovered tool that is deployed.
func attachDashboards(observability gin.H, databases []dbConnectionInfo) {
	deployed := map[string]bool{}
	for _, d := range databases {
		deployed[d.Platform] = true
	}
	for tool, v := range observability {
		info, ok := v.(gin.H)
		if !ok {
			continue
		}
		if dep, _ := info["deployed"].(bool); !dep {
			continue
		}
		if links := dashboardLinks(readDashboardRecords(tool), toolWebUI(info), deployed); len(links) > 0 {
			info["dashboards"] = links
		}
	}
}
