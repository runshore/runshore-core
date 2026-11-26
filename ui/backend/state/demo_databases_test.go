package state

import "testing"

func TestDemoDatabasesFromKubernetesFacts(t *testing.T) {
	facts := []map[string]string{
		{"runtime": "kubernetes", "namespace": "postgres", "name": "postgres-0", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "mongodb", "name": "mongodb-0", "status": "Pending 0/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "pmm", "name": "pmm-0", "status": "Running 1/1 ready, 0 restarts"},
	}
	got := demoDatabasesFromFacts("kubernetes", facts)
	if len(got) != 2 {
		t.Fatalf("want postgresql and mongodb only, got %+v", got)
	}
	if got[0].Engine != "postgresql" || got[0].Status != "running" || got[0].Location != "postgres" {
		t.Errorf("postgresql: %+v", got[0])
	}
	if got[1].Engine != "mongodb" || got[1].Status != "stopped" {
		t.Errorf("mongodb not running must show stopped: %+v", got[1])
	}
}

func TestDemoDatabasesNoneWhenNothingDeployed(t *testing.T) {
	if got := demoDatabasesFromFacts("kubernetes", nil); len(got) != 0 {
		t.Fatalf("nothing deployed must list nothing: %+v", got)
	}
}

func TestDemoDatabasesFromDockerFacts(t *testing.T) {
	facts := []map[string]string{{"runtime": "docker", "name": "mysql-assessment", "status": "Up 3 minutes"}}
	got := demoDatabasesFromFacts("docker", facts)
	if len(got) != 1 || got[0].Engine != "mysql" || got[0].Status != "running" || got[0].Where != "docker" {
		t.Fatalf("docker mysql: %+v", got)
	}
}
