package routes

import (
	"testing"

	"database-assessment-platform/state"
)

// A saved demo record follows what is deployed (26 Nov 2026: demo-postgresql stayed listed after
// PostgreSQL was destroyed in DEMO). Customer records always stay.
func TestVisibleCustomerDBsFollowDeployedDemo(t *testing.T) {
	list := []customerDB{
		{Name: "acme-mysql", Engine: "mysql", Owner: OwnerCustomer},
		{Name: "demo-mysql", Engine: "mysql", Owner: OwnerRunShore},
		{Name: "demo-postgresql", Engine: "postgresql", Owner: OwnerRunShore},
		{Name: "demo-postgresql-copy", Engine: "postgresql", Owner: OwnerRunShore},
	}
	names := func(l []customerDB) map[string]bool {
		m := map[string]bool{}
		for _, d := range l {
			m[d.Name] = true
		}
		return m
	}
	got := names(visibleCustomerDBs(list, []state.DemoDatabase{{Engine: "mysql", Status: "running"}}))
	if !got["acme-mysql"] || !got["demo-mysql"] || got["demo-postgresql"] || !got["demo-postgresql-copy"] {
		t.Errorf("mysql deployed only: %v", got)
	}
	got = names(visibleCustomerDBs(list, nil))
	if !got["acme-mysql"] || got["demo-mysql"] || got["demo-postgresql"] {
		t.Errorf("nothing deployed: %v", got)
	}
	got = names(visibleCustomerDBs(list, []state.DemoDatabase{{Engine: "mysql"}, {Engine: "postgresql"}}))
	if len(got) != 4 {
		t.Errorf("both deployed: %v", got)
	}
}
