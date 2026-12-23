package routes

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/gin-gonic/gin"
)

func TestDashboardLinksOnlyDeployedDatabases(t *testing.T) {
	recs := []dashboardRecord{
		{Database: "*", Title: "Overview", Path: "/en-US/app/search/dbplat_database_overview"},
		{Database: "mysql", Title: "Workload - MySQL", Path: "/en-US/app/search/dbplat_workload_mysql"},
		{Database: "postgres", Title: "Workload - PostgreSQL", Path: "/en-US/app/search/dbplat_workload_postgres"},
		{Database: "mongodb", Note: "PMM does not monitor this database"},
	}
	got := dashboardLinks(recs, "http://localhost:18000/", map[string]bool{"mysql": true, "mongodb": true})
	if len(got) != 3 {
		t.Fatalf("want mysql, mongodb note, overview; got %v", got)
	}
	if got[0]["url"] != "http://localhost:18000/en-US/app/search/dbplat_workload_mysql" || got[0]["label"] != "Dashboard (MySQL)" {
		t.Fatalf("mysql row wrong: %v", got[0])
	}
	if got[1]["note"] != "PMM does not monitor this database" || got[1]["url"] != nil {
		t.Fatalf("mongodb note row wrong: %v", got[1])
	}
	if got[2]["label"] != "Dashboard (all databases)" {
		t.Fatalf("overview row wrong: %v", got[2])
	}
}

func TestDashboardLinksAssessmentRowAfterWorkload(t *testing.T) { // dbplat-assessment-dashboards
	recs := []dashboardRecord{
		{Database: "mysql", Kind: "assessment", Title: "Assessment - MySQL", Path: "/a"},
		{Database: "mysql", Title: "Workload - MySQL", Path: "/w"},
	}
	got := dashboardLinks(recs, "http://localhost:18000/", map[string]bool{"mysql": true})
	if len(got) != 2 || got[0]["label"] != "Dashboard (MySQL)" || got[1]["label"] != "Assessment (MySQL)" {
		t.Fatalf("want workload row then assessment row, got %v", got)
	}
}

func TestDashboardLinksBaseFromWebUIPath(t *testing.T) {
	got := dashboardLinks([]dashboardRecord{{Database: "*", Title: "O", Path: "/graph/d/dbplat-overview"}},
		"https://127.0.0.1:18443/graph/login", nil)
	if len(got) != 1 || got[0]["url"] != "https://127.0.0.1:18443/graph/d/dbplat-overview" {
		t.Fatalf("got %v", got)
	}
	if got := dashboardLinks([]dashboardRecord{{Database: "*", Path: "/x"}}, "", nil); len(got) != 0 {
		t.Fatalf("no web UI and no url: no link expected, got %v", got)
	}
	abs := dashboardLinks([]dashboardRecord{{Database: "*", Title: "NR", URL: "https://one.newrelic.com/x"}}, "", nil)
	if len(abs) != 1 || abs[0]["url"] != "https://one.newrelic.com/x" {
		t.Fatalf("absolute url: %v", abs)
	}
}

func TestAttachDashboardsReadsStateFiles(t *testing.T) {
	root := t.TempDir()
	old := dashboardStateRoot
	dashboardStateRoot = func() (string, error) { return root, nil }
	defer func() { dashboardStateRoot = old }()
	dir := filepath.Join(root, "runtime", "state", "splunk")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	os.WriteFile(filepath.Join(dir, "dashboards.json"), []byte(`{"tool":"splunk","dashboards":[{"database":"mysql","title":"Workload - MySQL","path":"/en-US/app/search/dbplat_workload_mysql"}]}`), 0o644)
	obs := gin.H{
		"splunk": gin.H{"deployed": true, "webUI": "http://localhost:18000/"},
		"pmm":    gin.H{"deployed": true, "webUI": "https://127.0.0.1:18443/graph/login"}, // no state file
	}
	attachDashboards(obs, []dbConnectionInfo{{Platform: "mysql", Deployed: true}})
	links, _ := obs["splunk"].(gin.H)["dashboards"].([]gin.H)
	if len(links) != 1 || links[0]["url"] != "http://localhost:18000/en-US/app/search/dbplat_workload_mysql" {
		t.Fatalf("splunk links: %v", obs["splunk"])
	}
	if _, has := obs["pmm"].(gin.H)["dashboards"]; has {
		t.Fatalf("pmm has no state file, must have no dashboards")
	}
}

// dbplat-dashboard-kinds: every recorded kind is listed, per database in a fixed order.
func TestDashboardLinksAllKinds(t *testing.T) {
	recs := []dashboardRecord{
		{Database: "*", Kind: "overview", Title: "Platform Overview", URL: "https://nr/o"},
		{Database: "postgres", Kind: "assessment", Title: "Assessment - PostgreSQL", URL: "https://nr/a"},
		{Database: "postgres", Kind: "observability", Title: "K8s - POSTGRES Database Observability", URL: "https://nr/k"},
		{Database: "postgres", Title: "Workload - PostgreSQL", URL: "https://nr/w"},
		{Database: "*", Title: "Database platform - full overview", URL: "https://nr/f"},
		{Database: "mongodb", Kind: "observability", Title: "K8s - MONGODB", URL: "https://nr/m"},
	}
	got := dashboardLinks(recs, "", map[string]bool{"postgres": true})
	want := []string{"Dashboard (PostgreSQL)", "Observability (PostgreSQL)", "Assessment (PostgreSQL)", "Dashboard (all databases)", "Overview (all databases)"}
	if len(got) != len(want) {
		t.Fatalf("want %d rows (MongoDB not deployed: none), got %v", len(want), got)
	}
	for i, w := range want {
		if got[i]["label"] != w {
			t.Fatalf("row %d: want %q, got %v", i, w, got[i])
		}
	}
}
