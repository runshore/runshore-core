package routes

import "testing"

// stubDemoRegistration makes the lookup answer from a fixed table and restores it after the test.
func stubDemoRegistration(t *testing.T, registered map[string]bool) {
	t.Helper()
	old := demoDBRegistrationLookup
	demoDBRegistrationLookup = func(database, tool string) (bool, string, string) {
		if registered[database+"/"+tool] {
			return true, tool + "-ref", ""
		}
		return false, "", "no " + tool + " registration found"
	}
	t.Cleanup(func() { demoDBRegistrationLookup = old })
}

func demoCollectorFor(cols []collectorStatus, tool string) collectorStatus {
	for _, c := range cols {
		if c.Tool == tool {
			return c
		}
	}
	return collectorStatus{}
}

func TestDemoDBMonitorPostgresRegisteredWithPMM(t *testing.T) {
	stubDemoRegistration(t, map[string]bool{"postgres/pmm": true})
	checks, cols := demoDBMonitorResult("demo-postgresql")
	if got := demoCollectorFor(cols, "pmm").Status; got != "registered" {
		t.Fatalf("pmm: got %q, want registered", got)
	}
	if got := demoCollectorFor(cols, "newrelic").Status; got != "not_registered" {
		t.Fatalf("newrelic: got %q, want not_registered", got)
	}
	if len(cols) != len(collectorTools) {
		t.Fatalf("want one collector line per tool, got %d", len(cols))
	}
	if checks[0].Status != "PASS" {
		t.Fatalf("first check: %+v", checks[0])
	}
}

func TestDemoDBMonitorSybaseNotSupportedByPMM(t *testing.T) {
	stubDemoRegistration(t, map[string]bool{"sybase/splunk": true})
	_, cols := demoDBMonitorResult("demo-sybase")
	if got := demoCollectorFor(cols, "pmm").Status; got != "not_supported" {
		t.Fatalf("pmm for sybase: got %q, want not_supported", got)
	}
	if got := demoCollectorFor(cols, "splunk").Status; got != "registered" {
		t.Fatalf("splunk for sybase: got %q, want registered", got)
	}
}

func TestDemoDBMonitorNothingRegistered(t *testing.T) {
	stubDemoRegistration(t, map[string]bool{})
	checks, _ := demoDBMonitorResult("demo-mysql")
	last := checks[len(checks)-1]
	if last.Status != "WARN" {
		t.Fatalf("want a closing WARN when nothing is registered, got %+v", last)
	}
}
