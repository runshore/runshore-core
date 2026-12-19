package routes

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func collectorByTool(lines []collectorStatus) map[string]collectorStatus {
	m := map[string]collectorStatus{}
	for _, l := range lines {
		m[l.Tool] = l
	}
	return m
}

// One line per known tool, for every engine, in the same order.
func TestCustomerDBCollectorsEveryToolEveryEngine(t *testing.T) {
	for _, engine := range []string{"mysql", "postgresql", "mongodb", "sybase", "mariadb"} {
		lines := customerDBCollectors(engine, nil)
		if len(lines) != len(collectorTools) {
			t.Fatalf("%s: %d lines, want %d", engine, len(lines), len(collectorTools))
		}
		for i, l := range lines {
			if l.Tool != collectorTools[i].ID || l.Label == "" || l.Status == "" {
				t.Errorf("%s line %d: %+v", engine, i, l)
			}
		}
	}
}

// Real reading from demo-postgresql (26 Nov 2026), shape of MONITOR_JSON.
func TestCustomerDBCollectorsPMMRegistered(t *testing.T) {
	mon := json.RawMessage(`{"registered":true,"service_id":"607911f2","agents":[{"type":"postgres_exporter","status":"Running"},{"type":"postgresql_pgstatements_agent","status":"Running"}],"all_running":true,"up":1,"last_sample":1795712000,"sample_age_s":20,"checked_at":1795712020}`)
	c := collectorByTool(customerDBCollectors("postgresql", mon))
	if c["pmm"].Status != "registered" || !strings.Contains(string(c["pmm"].Agents), "postgres_exporter") {
		t.Errorf("pmm: %+v", c["pmm"])
	}
	if c["newrelic"].Status != "unknown" { // runshore-monitor-all: connected, but PMM's reading is not New Relic's
		t.Errorf("newrelic from PMM's reading: %+v", c["newrelic"])
	}
	for _, tool := range []string{"splunk"} { // runshore-cdb-splunk: connected; PMM's reading is not Splunk's
		if c[tool].Status != "unknown" {
			t.Errorf("%s: %+v", tool, c[tool])
		}
	}
}

func TestCustomerDBCollectorsPMMStates(t *testing.T) {
	if s := collectorByTool(customerDBCollectors("mysql", json.RawMessage(`{"registered":false,"agents":[],"up":null,"last_sample":null}`)))["pmm"]; s.Status != "not_registered" || s.Agents != nil {
		t.Errorf("not registered: %+v", s)
	}
	if s := collectorByTool(customerDBCollectors("mysql", nil))["pmm"]; s.Status != "unknown" {
		t.Errorf("no reading: %+v", s)
	}
	if s := collectorByTool(customerDBCollectors("mysql", json.RawMessage(`not json`)))["pmm"]; s.Status != "unknown" {
		t.Errorf("bad reading: %+v", s)
	}
	if s := collectorByTool(customerDBCollectors("sybase", nil))["pmm"]; s.Status != "not_supported" || !strings.Contains(s.Detail, "SAP ASE") {
		t.Errorf("sybase: %+v", s)
	}
	if s := collectorByTool(customerDBCollectors("sybase", nil))["splunk"]; s.Status != "unknown" {
		t.Errorf("sybase splunk: %+v", s)
	}
}

// The monitor endpoint returns the Collector lines next to the PMM reading.
func TestCustomerDBMonitorReturnsCollectors(t *testing.T) {
	r, root := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	script := filepath.Join(root, "observability/pmm/registration/remote/mysql/customer_db.sh")
	_ = os.MkdirAll(filepath.Dir(script), 0o755)
	_ = os.WriteFile(script, []byte(`#!/usr/bin/env bash
[ "$1" = monitor ] || { echo "RESULT=FAIL"; exit 1; }
echo "CHECK PASS registered"
echo 'MONITOR_JSON {"registered":true,"agents":[{"type":"mysqld_exporter","status":"Running"}],"all_running":true,"up":1,"last_sample":1795620000}'
echo "RESULT=OK"
`), 0o755)
	w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/monitor", "")
	var out struct {
		Collectors []collectorStatus `json:"collectors"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil || w.Code != 200 || len(out.Collectors) != len(collectorTools) {
		t.Fatalf("collectors: %d %s", w.Code, w.Body.String())
	}
	c := collectorByTool(out.Collectors)
	if c["pmm"].Status != "registered" || !strings.Contains(string(c["pmm"].Agents), "mysqld_exporter") || c["splunk"].Status != "not_registered" {
		t.Errorf("collectors: %+v", out.Collectors)
	}
}
