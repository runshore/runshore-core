package routes

// dbplat-obs-destroy-guard
//
// Guardrail: an observability tool (New Relic, PMM, Splunk) cannot be
// DESTROYED while any database is still registered with it, on any scope.
//
// Seen live: New Relic was destroyed while MySQL was still registered. The
// MySQL marker stayed REGISTERED and UNREGISTER then failed with
// `namespaces "newrelic" not found`. Destroying the tool first strands every
// registration that lives outside the tool's own namespace (state markers,
// exporters in the database namespace, collector config in the database CR).
//
// "Registered" is decided by exactly the same discovery the UI's
// registration status uses (registration_status.go), so the guard and the
// screen always agree.

import (
	"fmt"
	"strings"
	"sync"

	"database-assessment-platform/platform"
)

var observabilityGuardTools = map[string]string{
	"newrelic": "New Relic",
	"pmm":      "PMM",
	"splunk":   "Splunk",
}

var observabilityGuardDatabases = []struct{ id, name string }{
	{"postgres", "PostgreSQL"},
	{"mysql", "MySQL"},
	{"mongodb", "MongoDB"},
	{"sybase", "Sybase"},
}

// Replaceable in tests.
var (
	guardDiscoverDocker     = discoverDockerRegistration
	guardDiscoverKubernetes = discoverKubernetesRegistration
)

func init() {
	// The cloud (aws/azure/gcp) destroy route lives in the platform package,
	// which cannot import routes; it calls this hook instead.
	platform.ObservabilityDestroyGuard = observabilityDestroyBlocked
	platform.ObservabilityDestroyCommand = observabilityDestroyCommand // dbplat-destroy-unregisters-first
}

// observabilityDestroyBlocked returns "" when destroying tool on scope is
// allowed, otherwise the message to show instead of running the destroy.
func observabilityDestroyBlocked(tool, scope string) string {
	tool = strings.ToLower(strings.TrimSpace(tool))
	toolName, guarded := observabilityGuardTools[tool]
	if !guarded {
		return ""
	}
	if msg := customerDBDestroyBlocked(tool, toolName); msg != "" { // runshore-g6-backend
		return msg
	}
	scope = strings.ToLower(strings.TrimSpace(scope))
	if scope == "" {
		scope = "kubernetes"
	}
	discover := guardDiscoverKubernetes
	if scope == "docker" {
		discover = guardDiscoverDocker
	}

	registered := make([]bool, len(observabilityGuardDatabases))
	var wg sync.WaitGroup
	for i, db := range observabilityGuardDatabases {
		wg.Add(1)
		go func(i int, id string) {
			defer wg.Done()
			ok, _, _ := discover(id, tool)
			registered[i] = ok
		}(i, db.id)
	}
	wg.Wait()

	var still []string
	for i, db := range observabilityGuardDatabases {
		if registered[i] {
			still = append(still, db.name)
		}
	}
	if len(still) == 0 {
		return ""
	}
	return fmt.Sprintf(
		"[BLOCKED] %s is still registered with: %s (scope: %s).\n"+
			"Destroying %s first strands those registrations, and UNREGISTER then fails.\n"+
			"Nothing was changed.\n"+
			"Next: REGISTRATION -> %s -> UNREGISTER for %s, then DESTROY %s again.\n"+
			"STATUS: ERROR\n",
		toolName, strings.Join(still, ", "), scope,
		toolName,
		toolName, strings.Join(still, ", "), toolName,
	)
}

// dbplat-destroy-unregisters-first
// observabilityDestroyCommand returns the command DESTROY runs for tool on
// scope: for every database the Registration status shows as registered with
// the tool, a heading and that database's own UNREGISTER script, then the
// destroy itself, chained with && so a failed UNREGISTER stops it before
// anything is destroyed. Same discovery as the status and the guard. When a
// registered database has no UNREGISTER script, the guard's [BLOCKED] message
// is returned instead (second value) and nothing runs.
func observabilityDestroyCommand(tool, scope, destroyCmd string) (string, string) {
	tool = strings.ToLower(strings.TrimSpace(tool))
	toolName, guarded := observabilityGuardTools[tool]
	if !guarded {
		return destroyCmd, ""
	}
	if msg := customerDBDestroyBlocked(tool, toolName); msg != "" { // runshore-g6-backend
		return "", msg
	}
	scope = strings.ToLower(strings.TrimSpace(scope))
	if scope == "" {
		scope = "kubernetes"
	}
	discover := guardDiscoverKubernetes
	if scope == "docker" {
		discover = guardDiscoverDocker
	}
	registered := make([]bool, len(observabilityGuardDatabases))
	var wg sync.WaitGroup
	for i, db := range observabilityGuardDatabases {
		wg.Add(1)
		go func(i int, id string) {
			defer wg.Done()
			ok, _, _ := discover(id, tool)
			registered[i] = ok
		}(i, db.id)
	}
	wg.Wait()

	var steps, names []string
	for i, db := range observabilityGuardDatabases {
		if !registered[i] {
			continue
		}
		script, ok := guardUnregisterScript(tool, db.id, scope)
		if !ok {
			return "", observabilityDestroyBlocked(tool, scope)
		}
		names = append(names, db.name)
		steps = append(steps,
			"echo "+shellQuote(fmt.Sprintf("== %s DESTROY, step %d: %s is still registered with %s -- UNREGISTER it first ==", toolName, len(names), db.name, toolName)),
			fmt.Sprintf("SCOPE=%s bash %s", scope, script))
	}
	if len(names) == 0 {
		return destroyCmd, ""
	}
	steps = append(steps,
		"echo "+shellQuote(fmt.Sprintf("== Unregistered from %s: %s -- now DESTROY %s ==", toolName, strings.Join(names, ", "), toolName)),
		destroyCmd)
	return strings.Join(steps, " && "), ""
}

// guardUnregisterScript: the UNREGISTER script the REGISTRATION panel runs.
// Replaceable in tests.
var guardUnregisterScript = func(tool, db, scope string) (string, bool) {
	var p string
	if scope == "docker" {
		p = fmt.Sprintf("observability/%s/registration/docker/%s/unregister.sh", tool, db)
	} else {
		var ok bool
		if p, ok = kubernetesUnregistrationScripts[tool+":"+db]; !ok {
			return "", false
		}
	}
	exists, err := repositoryScriptExists(p)
	return p, err == nil && exists
}

func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}
