package routes

import (
	"strings"
	"testing"
)

// dbplat-conninfo-passwords
func TestEveryDatabaseHasACredentialSource(t *testing.T) {
	for _, db := range []string{"postgres", "mysql", "mongodb", "sybase"} {
		if _, ok := kubernetesCredentialSources[db]; !ok {
			t.Errorf("%s: no Kubernetes credential source", db)
		}
		if _, ok := dockerCredentialSources[db]; !ok {
			t.Errorf("%s: no Docker credential source", db)
		}
	}
	for _, d := range kubernetesDatabaseDefinitions() {
		if d.Username == "" {
			t.Errorf("%s: no username, so CONNECTION INFO shows no password row", d.Platform)
		}
	}
}

func TestDockerCredentialPrefersContainerEnv(t *testing.T) {
	env := []string{"POSTGRES_USER=app", "POSTGRES_PASSWORD=from-container"}
	u, p := dockerDatabaseCredential("postgres", env)
	if u != "app" || p != "from-container" {
		t.Errorf("got %q/%q", u, p)
	}
	u, _ = dockerDatabaseCredential("mysql", []string{"MYSQL_ROOT_PASSWORD=x"})
	if u != "root" {
		t.Errorf("mysql default user: got %q", u)
	}
}

func TestNewRelicDetailsNeverReturnTheKey(t *testing.T) {
	// no cluster here: kubectlOutput returns "" -> licence "not found", no key anywhere
	d, _ := newRelicKubernetesDetails("")
	for k, v := range d {
		if strings.Contains(strings.ToLower(v), "nral") {
			t.Errorf("%s looks like a key: %q", k, v)
		}
	}
	if d["Web UI"] == "" {
		t.Error("no Web UI link")
	}
}
