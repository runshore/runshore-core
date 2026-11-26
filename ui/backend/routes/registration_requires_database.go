package routes

// dbplat-register-requires-db
//
// REGISTER is refused up front when the database is not deployed in the
// current scope -- the same rule for every database (MySQL, PostgreSQL,
// MongoDB, Sybase), every tool (Splunk, New Relic, PMM) and every scope
// (Docker, local Kubernetes, AWS, Azure, GCP). Seen live (27 Oct, Azure):
// SPLUNK REGISTER (MongoDB) on a new cluster without MongoDB went into the
// script and stopped without a reason.
// Kubernetes family: the database namespace (databaseAbsent). Docker: the
// database container. When the cluster or Docker cannot be asked, nothing is
// blocked here (the preflight and the scripts decide). UNREGISTER is never
// blocked: it must still clean up a record left after the database is gone.

import (
	"os/exec"
	"strings"
)

var dockerDatabaseContainers = map[string]string{
	"mysql":    "mysql-assessment",
	"postgres": "postgres-assessment",
	"mongodb":  "mongodb-assessment",
	"sybase":   "sybase-assessment",
}

// Replaceable in tests. (exists, known): known=false when Docker could not be asked.
var dockerContainerExists = func(name string) (bool, bool) {
	out, err := exec.Command("docker", "inspect", "--type", "container", "--format", "{{.Name}}", name).CombinedOutput()
	if err == nil {
		return true, true
	}
	if strings.Contains(strings.ToLower(string(out)), "no such") {
		return false, true
	}
	return false, false
}

func dockerDatabaseAbsent(database string) (bool, string) {
	name, ok := dockerDatabaseContainers[database]
	if !ok {
		return false, ""
	}
	exists, known := dockerContainerExists(name)
	if known && !exists {
		return true, "Database is not deployed (container " + name + " absent) -- nothing can be registered"
	}
	return false, ""
}

func databaseLabel(database string) string {
	if n, ok := dashboardDatabaseNames[database]; ok {
		return n
	}
	return database
}

// guardedRegisterCommand returns cmd unchanged when the database is (or may be)
// deployed, otherwise a command that prints why REGISTER was refused and fails.
func guardedRegisterCommand(database, tool, cmd string, absent func(string) (bool, string)) string {
	gone, reason := absent(database)
	if !gone {
		return cmd
	}
	db := databaseLabel(database)
	return "printf '%s\\n' " +
		shellQuote("[BLOCKED] "+strings.ToUpper(tool)+" REGISTER ("+db+"): "+reason+".") + " " +
		shellQuote("          Nothing was changed. DEPLOY "+db+" in this scope first, then REGISTER again.") +
		"; exit 1"
}
