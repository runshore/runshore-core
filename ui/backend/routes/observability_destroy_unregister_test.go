package routes

import (
	"strings"
	"testing"

	"database-assessment-platform/platform"
)

// dbplat-destroy-unregisters-first
func TestDestroyUnregistersFirst(t *testing.T) {
	if platform.ObservabilityDestroyCommand == nil {
		t.Fatal("cloud destroy command hook not installed")
	}
	oldD, oldK, oldU := guardDiscoverDocker, guardDiscoverKubernetes, guardUnregisterScript
	defer func() { guardDiscoverDocker, guardDiscoverKubernetes, guardUnregisterScript = oldD, oldK, oldU }()
	guardUnregisterScript = func(tool, db, scope string) (string, bool) {
		if db == "postgres" {
			return "", false
		}
		return "observability/" + tool + "/registration/" + scope + "/" + db + "/unregister.sh", true
	}
	guardDiscoverKubernetes = fakeDiscover(map[string]bool{"mongodb/pmm": true, "mysql/pmm": true, "postgres/newrelic": true})
	guardDiscoverDocker = fakeDiscover(map[string]bool{})

	cmd, msg := observabilityDestroyCommand("pmm", "kubernetes", "SCOPE=kubernetes destroy.sh")
	if msg != "" {
		t.Fatalf("unexpected block: %q", msg)
	}
	iMy := strings.Index(cmd, "SCOPE=kubernetes bash observability/pmm/registration/kubernetes/mysql/unregister.sh")
	iMo := strings.Index(cmd, "SCOPE=kubernetes bash observability/pmm/registration/kubernetes/mongodb/unregister.sh")
	iD := strings.LastIndex(cmd, "&& SCOPE=kubernetes destroy.sh")
	if iMy < 0 || iMo < 0 || iD < 0 || !(iMy < iD && iMo < iD) {
		t.Fatalf("want both UNREGISTERs before the destroy, chained with &&: %q", cmd)
	}
	if strings.Contains(strings.ToUpper(cmd), "RUNNING") {
		t.Fatalf("headings must not contain the word the app reads as a working workload: %q", cmd)
	}
	if c2, m2 := observabilityDestroyCommand("pmm", "docker", "bash d.sh"); c2 != "bash d.sh" || m2 != "" {
		t.Fatalf("nothing registered on docker: want the plain destroy, got %q %q", c2, m2)
	}
	if _, m3 := observabilityDestroyCommand("newrelic", "aws", "x"); !strings.Contains(m3, "[BLOCKED]") {
		t.Fatalf("a registered database without an UNREGISTER script must keep the block: %q", m3)
	}
	if c4, _ := observabilityDestroyCommand("mysql", "kubernetes", "db.sh"); c4 != "db.sh" {
		t.Fatalf("a database destroy is not changed: %q", c4)
	}
	if q := shellQuote("it's"); q != `'it'\''s'` {
		t.Fatalf("shellQuote: %q", q)
	}
}
