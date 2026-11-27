package state

import "testing"

func TestDemoDatabasesFromKubernetesFacts(t *testing.T) {
	facts := []map[string]string{
		{"runtime": "kubernetes", "namespace": "mysql", "name": "pxc-db-pxc-0", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "mysql", "name": "pxc-db-haproxy-0", "status": "Running 2/2 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "mysql", "name": "minio-66dc5dcd8b-ab123", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "postgres", "name": "platform-postgres-1", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "postgres", "name": "minio-77dc5dcd8b-ab123", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "mongodb", "name": "mongodb-psmdb-db-rs0-0", "status": "Running 4/4 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "mongodb", "name": "mongodb-psmdb-db-rs0-1", "status": "Running 4/4 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "mongodb", "name": "mongodb-psmdb-db-rs0-2", "status": "Pending 0/4 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "mongodb", "name": "psmdb-operator-67d6ffc8bf-ab123", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "mongodb", "name": "minio-88dc5dcd8b-ab123", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "sybase", "name": "platform-sybase-cdd6f67bc-2vzj6", "status": "Running 2/2 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "sybase", "name": "otel-collector-sybase-abc12", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "pmm", "name": "pmm-server-0", "status": "Running 1/1 ready, 0 restarts"},
	}

	got := demoDatabasesFromFacts("kubernetes", facts)
	if len(got) != 4 {
		t.Fatalf("want all four database workloads only, got %+v", got)
	}
	want := []string{"mysql", "postgresql", "mongodb", "sybase"}
	for i, engine := range want {
		if got[i].Engine != engine {
			t.Errorf("row %d: want %s, got %+v", i, engine, got[i])
		}
		if got[i].Status != "running" {
			t.Errorf("%s should be running: %+v", engine, got[i])
		}
	}
}

func TestDemoDatabasesIgnoreHelperOnlyNamespaces(t *testing.T) {
	facts := []map[string]string{
		{"runtime": "kubernetes", "namespace": "mysql", "name": "pxc-db-haproxy-0", "status": "Running 2/2 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "mysql", "name": "minio-0", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "postgres", "name": "minio-0", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "mongodb", "name": "psmdb-operator-0", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "mongodb", "name": "minio-0", "status": "Running 1/1 ready, 0 restarts"},
		{"runtime": "kubernetes", "namespace": "sybase", "name": "otel-collector-sybase-abc12", "status": "Running 1/1 ready, 0 restarts"},
	}
	if got := demoDatabasesFromFacts("kubernetes", facts); len(got) != 0 {
		t.Fatalf("helper pods must not make databases appear deployed: %+v", got)
	}
	if status, known := deriveDatabaseStatus("postgresql", "kubernetes", facts); !known || status != "stopped" {
		t.Fatalf("helper-only Postgres namespace must derive stopped, got %q known=%v", status, known)
	}
}

func TestKubernetesDatabasePodNames(t *testing.T) {
	cases := []struct {
		engine string
		name   string
		want   bool
	}{
		{"mysql", "pxc-db-pxc-0", true},
		{"mysql", "pxc-db-haproxy-0", false},
		{"postgresql", "platform-postgres-1", true},
		{"postgres", "minio-0", false},
		{"mongodb", "mongodb-psmdb-db-rs0-2", true},
		{"mongodb", "psmdb-operator-0", false},
		{"sybase", "platform-sybase-cdd6f67bc-2vzj6", true},
		{"sybase", "otel-collector-sybase-abc12", false},
	}
	for _, tc := range cases {
		t.Run(tc.engine+"/"+tc.name, func(t *testing.T) {
			if got := isKubernetesDatabasePod(tc.engine, tc.name); got != tc.want {
				t.Fatalf("isKubernetesDatabasePod(%q, %q) = %v, want %v", tc.engine, tc.name, got, tc.want)
			}
		})
	}
}

func TestDemoDatabasesPendingDatabasePodIsStopped(t *testing.T) {
	facts := []map[string]string{{
		"runtime": "kubernetes", "namespace": "mongodb", "name": "mongodb-psmdb-db-rs0-2",
		"status": "Pending 0/4 ready, 0 restarts",
	}}
	got := demoDatabasesFromFacts("kubernetes", facts)
	if len(got) != 1 || got[0].Engine != "mongodb" || got[0].Status != "stopped" {
		t.Fatalf("a present but non-running database pod must be listed as stopped: %+v", got)
	}
	if status, known := deriveDatabaseStatus("mongodb", "kubernetes", facts); !known || status != "stopped" {
		t.Fatalf("pending MongoDB pod must derive stopped, got %q known=%v", status, known)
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
