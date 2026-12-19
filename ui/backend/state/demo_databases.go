package state

// dbplat-demo-databases: the databases RunShore deployed itself for the demo,
// found live from the same discovery GET /api/v1/state uses. Nothing is stored:
// a database appears while it is deployed and disappears once it is destroyed.

import (
	"strings"

	"database-assessment-platform/scope"
)

// DemoDatabase is one demo database RunShore deployed, as discovery sees it now.
type DemoDatabase struct {
	Engine   string // mysql, postgresql, mongodb, sybase (the ids the screens use)
	Status   string // running or stopped
	Where    string // kubernetes or docker
	Location string // Kubernetes namespace or Docker container name
}

// demoEngines are every engine RunShore deploys for the demo, in screen order.
var demoEngines = []string{"mysql", "postgresql", "mongodb", "sybase"}

// DemoDatabases reports the demo databases present on the active scope right now.
// Multicloud has no live discovery yet, so it reports none rather than guessing.
func DemoDatabases() []DemoDatabase {
	svc, err := scope.NewService()
	if err != nil {
		return nil
	}
	cur, err := svc.Current()
	if err != nil {
		return nil
	}
	switch provider := strings.ToLower(strings.TrimSpace(cur.Provider)); provider {
	case "kubernetes":
		return demoDatabasesFromFacts(provider, discoverKubernetesPods())
	case "docker":
		return demoDatabasesFromFacts(provider, discoverDockerContainers())
	default:
		return nil
	}
}

// demoDatabasesFromFacts lists engines whose database workload is present,
// excluding helper pods that may remain after the database is destroyed.
func demoDatabasesFromFacts(provider string, facts []map[string]string) []DemoDatabase {
	out := []DemoDatabase{}
	for _, engine := range demoEngines {
		var location string
		var ok bool
		if provider == "kubernetes" {
			location, ok = kubernetesNamespaceForDatabase(engine)
		} else {
			location, ok = dockerContainerNameForDatabase(engine)
		}
		if !ok {
			continue
		}
		present := false
		for _, fact := range facts {
			if fact["runtime"] != provider {
				continue
			}
			if (provider == "kubernetes" && fact["namespace"] == location && isKubernetesDatabasePod(engine, fact["name"])) ||
				(provider == "docker" && strings.ToLower(fact["name"]) == location) {
				present = true
				break
			}
		}
		if !present {
			continue
		}
		status, _ := deriveDatabaseStatus(engine, provider, facts)
		out = append(out, DemoDatabase{Engine: engine, Status: status, Where: provider, Location: location})
	}
	return out
}
