package routes

import (
	"strings"
	"testing"
)

// runshore-monitor-all: fake adapters, so the test needs no cluster.
func withFakeMonitor(t *testing.T, answers map[string]string) *[]string {
	t.Helper()
	asked := []string{}
	old := customerDBMonitorRunner
	customerDBMonitorRunner = func(root string, rec customerDB, action, tool string) ([]customerDBCheck, string, string, string) {
		asked = append(asked, tool+":"+action)
		out := answers[tool]
		checks, result, address := parseCustomerDBOutput(out)
		return checks, result, address, out
	}
	t.Cleanup(func() { customerDBMonitorRunner = old })
	return &asked
}

const nrOK = "CHECK PASS x has its nri-mysql entry in New Relic\nMONITOR_JSON {\"tool\":\"newrelic\",\"registered\":true,\"collector\":\"nri-mysql\"}\nRESULT=OK\n"

const pmmNotReg = "CHECK FAIL wordpress-mysql is not registered in PMM\nMONITOR_JSON {\"registered\":false,\"agents\":[],\"up\":null}\nRESULT=FAIL\n"

// New Relic only (PMM cleared): PMM is still asked (it is the authority on PMM) and says not
// registered, which is only a warning; New Relic is asked; the check passes.
func TestMonitorAllNewRelicOnly(t *testing.T) {
	asked := withFakeMonitor(t, map[string]string{"pmm": pmmNotReg, "newrelic": nrOK})
	rec := customerDB{Name: "wordpress-mysql", Engine: "mysql", Tools: map[string]bool{"newrelic": true}}
	checks, result, _, cols := customerDBMonitorAll("", rec)
	if result != "OK" || len(*asked) != 2 || (*asked)[0] != "pmm:monitor" || (*asked)[1] != "newrelic:monitor" {
		t.Fatalf("result %s asked %v checks %+v", result, *asked, checks)
	}
	if len(checks) != 2 || checks[0].Status != "WARN" || !strings.HasPrefix(checks[0].Text, "PMM: ") || checks[1].Status != "PASS" || !strings.HasPrefix(checks[1].Text, "New Relic: ") {
		t.Errorf("checks %+v", checks)
	}
	c := collectorByTool(cols)
	if c["newrelic"].Status != "registered" || c["newrelic"].Detail != "Collector: nri-mysql" {
		t.Errorf("newrelic %+v", c["newrelic"])
	}
	if c["pmm"].Status != "not_registered" || c["splunk"].Status != "not_registered" {
		t.Errorf("pmm %+v splunk %+v", c["pmm"], c["splunk"])
	}
}

// Sybase: PMM does not support it, New Relic is asked.
func TestMonitorAllSybase(t *testing.T) {
	asked := withFakeMonitor(t, map[string]string{"newrelic": strings.ReplaceAll(nrOK, "nri-mysql", "nri-db")})
	rec := customerDB{Name: "spring-ase", Engine: "sybase", Tools: map[string]bool{"newrelic": true}}
	_, result, _, cols := customerDBMonitorAll("", rec)
	c := collectorByTool(cols)
	if result != "OK" || len(*asked) != 1 || c["pmm"].Status != "not_supported" || c["newrelic"].Status != "registered" {
		t.Fatalf("result %s asked %v cols %+v", result, *asked, cols)
	}
}

// PMM and New Relic both registered: both asked; one failing fails the check, with the tool named.
func TestMonitorAllBothOneFails(t *testing.T) {
	pmmOK := "CHECK PASS registered\nMONITOR_JSON {\"registered\":true,\"agents\":[],\"up\":1}\nRESULT=OK\n"
	nrBad := "CHECK FAIL x is not registered with New Relic\nMONITOR_JSON {\"tool\":\"newrelic\",\"registered\":false,\"collector\":\"nri-mysql\"}\nRESULT=FAIL\n"
	asked := withFakeMonitor(t, map[string]string{"pmm": pmmOK, "newrelic": nrBad})
	rec := customerDB{Name: "wordpress-mysql", Engine: "mysql", Registered: true, Tools: map[string]bool{"newrelic": true}}
	checks, result, pmm, cols := customerDBMonitorAll("", rec)
	c := collectorByTool(cols)
	if result != "FAIL" || len(*asked) != 2 || pmm == nil || c["pmm"].Status != "registered" || c["newrelic"].Status != "not_registered" {
		t.Fatalf("result %s asked %v cols %+v", result, *asked, cols)
	}
	if !strings.HasPrefix(checks[0].Text, "PMM: ") || !strings.HasPrefix(checks[1].Text, "New Relic: ") {
		t.Errorf("checks %+v", checks)
	}
}

// Registered nowhere: only PMM is asked; its failure is the check's failure.
func TestMonitorAllNotRegistered(t *testing.T) {
	asked := withFakeMonitor(t, map[string]string{"pmm": pmmNotReg})
	checks, result, _, cols := customerDBMonitorAll("", customerDB{Name: "x", Engine: "postgresql"})
	c := collectorByTool(cols)
	if result != "FAIL" || len(*asked) != 1 || checks[0].Status != "FAIL" || c["pmm"].Status != "not_registered" || c["newrelic"].Status != "not_registered" {
		t.Fatalf("result %s asked %v checks %+v cols %+v", result, *asked, checks, cols)
	}
}

// Sybase registered nowhere: no tool to ask, and the check says so.
func TestMonitorAllSybaseNowhere(t *testing.T) {
	asked := withFakeMonitor(t, map[string]string{})
	checks, result, _, _ := customerDBMonitorAll("", customerDB{Name: "s", Engine: "sybase"})
	if result != "FAIL" || len(*asked) != 0 || !strings.Contains(checks[0].Text, "not registered with any monitoring tool") {
		t.Fatalf("result %s asked %v checks %+v", result, *asked, checks)
	}
}

// The record says PMM, but PMM says no: PMM's own answer wins, and the check fails.
func TestMonitorAllPMMRecordStale(t *testing.T) {
	withFakeMonitor(t, map[string]string{"pmm": pmmNotReg, "newrelic": nrOK})
	rec := customerDB{Name: "w", Engine: "mysql", Registered: true, Tools: map[string]bool{"newrelic": true}}
	_, result, _, cols := customerDBMonitorAll("", rec)
	if result != "FAIL" || collectorByTool(cols)["pmm"].Status != "not_registered" {
		t.Fatalf("result %s cols %+v", result, cols)
	}
}
