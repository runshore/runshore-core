package routes

import (
	"strings"
	"testing"

	"database-assessment-platform/platform"
)

func fakeDiscover(reg map[string]bool) func(string, string) (bool, string, string) {
	return func(db, tool string) (bool, string, string) {
		return reg[db+"/"+tool], "", ""
	}
}

func TestObservabilityDestroyGuard(t *testing.T) {
	if platform.ObservabilityDestroyGuard == nil {
		t.Fatal("cloud destroy hook not installed")
	}
	oldD, oldK := guardDiscoverDocker, guardDiscoverKubernetes
	defer func() { guardDiscoverDocker, guardDiscoverKubernetes = oldD, oldK }()

	guardDiscoverKubernetes = fakeDiscover(map[string]bool{"mysql/newrelic": true, "mongodb/newrelic": true})
	guardDiscoverDocker = fakeDiscover(map[string]bool{"postgres/pmm": true})

	msg := observabilityDestroyBlocked("newrelic", "kubernetes")
	if !strings.Contains(msg, "[BLOCKED] New Relic is still registered with: MySQL, MongoDB (scope: kubernetes)") ||
		!strings.Contains(msg, "STATUS: ERROR") {
		t.Fatalf("kubernetes newrelic: unexpected message %q", msg)
	}
	if m := observabilityDestroyBlocked("NewRelic", "aws"); !strings.Contains(m, "scope: aws") {
		t.Fatalf("cloud scope must use the kubernetes discovery: %q", m)
	}
	if m := observabilityDestroyBlocked("newrelic", "docker"); m != "" {
		t.Fatalf("docker newrelic has nothing registered, want allowed: %q", m)
	}
	if m := observabilityDestroyBlocked("pmm", "docker"); !strings.Contains(m, "PMM is still registered with: PostgreSQL (scope: docker)") {
		t.Fatalf("explicit docker scope: %q", m)
	}
	if m := observabilityDestroyBlocked("splunk", "gcp"); m != "" {
		t.Fatalf("splunk nothing registered: %q", m)
	}
	for _, target := range []string{"postgres", "kubernetes", "full", "infrastructure"} {
		if m := observabilityDestroyBlocked(target, "kubernetes"); m != "" {
			t.Fatalf("%s is not an observability tool, must not be guarded: %q", target, m)
		}
	}
}
