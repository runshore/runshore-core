package scope

import (
	"os"
	"path/filepath"
	"testing"
)

// fakeCloudKubectl puts a stand-in kubectl first on PATH: it knows one context
// ("cloud-ctx"), lets it be activated, and its API never answers (readyz fails)
// -- a cloud cluster that is stopped, broken or half-destroyed.
func fakeCloudKubectl(t *testing.T) {
	t.Helper()
	dir := t.TempDir()
	state := filepath.Join(dir, "current")
	script := `#!/bin/sh
case "$*" in
  "config get-contexts -o name") echo cloud-ctx ;;
  "config use-context "*) echo "$3" > "` + state + `" ;;
  "config current-context") cat "` + state + `" ;;
  *readyz*) echo "The connection to the server was refused" >&2; exit 1 ;;
esac
`
	if err := os.WriteFile(filepath.Join(dir, "kubectl"), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", dir+string(os.PathListSeparator)+os.Getenv("PATH"))
}

// TestCloudScopeSelectableWhenClusterUnreachable: AWS, Azure and GCP must stay
// selectable when their cluster does not answer (GKE in ERROR, Oct 2026), so
// DESTROY can run. The cloud context is still activated.
func TestCloudScopeSelectableWhenClusterUnreachable(t *testing.T) {
	fakeCloudKubectl(t)
	for _, rt := range []string{"AWS EKS", "Azure AKS", "GCP GKE"} {
		if err := switchCloudKubectlContext("cloud-ctx", rt); err != nil {
			t.Errorf("%s: unreachable cluster must not block the scope: %v", rt, err)
		}
	}
	if got := commandOutput("kubectl", "config", "current-context"); got != "cloud-ctx" {
		t.Errorf("cloud context not activated: got %q", got)
	}
}

// TestCloudScopeStillRefusesMissingContext: tolerance is only for an
// unreachable API -- a context that does not exist is still an error.
func TestCloudScopeStillRefusesMissingContext(t *testing.T) {
	fakeCloudKubectl(t)
	if err := switchCloudKubectlContext("no-such-ctx", "GCP GKE"); err == nil {
		t.Error("missing context must still be refused")
	}
}

// TestStrictSwitchStillReportsUnreachable: switchKubectlContext itself still
// reports an unreachable API; only the cloud wrapper tolerates it.
func TestStrictSwitchStillReportsUnreachable(t *testing.T) {
	fakeCloudKubectl(t)
	if err := switchKubectlContext("cloud-ctx", "local Kubernetes"); err == nil {
		t.Error("strict switch must still refuse an unreachable cluster")
	}
}
