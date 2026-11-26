package routes

// dbplat-registered-needs-db
//
// A database cannot be registered with a tool while the database itself is not
// deployed. Seen live: a Splunk registration record for PostgreSQL from
// 10 September (PostgreSQL long since destroyed) made the app show it as
// registered and blocked DESTROY Splunk. Kubernetes registration status (and
// so the observability DESTROY guardrail) therefore first checks that the
// database's namespace exists. Same rule for every database and tool.

import (
	"os/exec"
	"strings"
)

var databaseNamespaces = map[string]string{
	"postgres": "postgres",
	"mysql":    "mysql",
	"mongodb":  "mongodb",
	"sybase":   "sybase",
}

// Replaceable in tests. Returns (exists, known); known=false when the cluster
// could not be asked (then the normal registration check decides).
var namespaceExists = func(ns string) (bool, bool) {
	out, err := exec.Command("kubectl", "get", "namespace", ns, "-o", "name", "--request-timeout=10s").CombinedOutput()
	if err == nil {
		return true, true
	}
	text := strings.ToLower(string(out))
	if strings.Contains(text, "notfound") || strings.Contains(text, "not found") {
		return false, true
	}
	return false, false
}

// databaseAbsent reports whether the database is known NOT to be deployed.
func databaseAbsent(database string) (bool, string) {
	ns, ok := databaseNamespaces[database]
	if !ok {
		return false, ""
	}
	exists, known := namespaceExists(ns)
	if known && !exists {
		return true, "Database is not deployed (namespace " + ns + " absent) -- nothing can be registered"
	}
	return false, ""
}
