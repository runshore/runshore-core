package scope

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// fakeKubectl puts a stand-in kubectl first on PATH. Contexts, readiness and
// use-context failure are controlled per test; the active context is a file.
func fakeKubectl(t *testing.T, contexts string, ready bool, useFails bool, active string) string {
	t.Helper()
	dir := t.TempDir()
	state := filepath.Join(dir, "current")
	if err := os.WriteFile(state, []byte(active), 0o600); err != nil {
		t.Fatal(err)
	}
	readyRC, useRC := "1", "0"
	if ready {
		readyRC = "0"
	}
	if useFails {
		useRC = "1"
	}
	script := "#!/bin/sh\n" +
		"case \"$*\" in\n" +
		"  'config get-contexts -o name') printf '%s\\n' " + strings.Join(strings.Fields(contexts), " ") + " ;;\n" +
		"  'config use-context '*) [ " + useRC + " = 0 ] || exit 1; printf '%s' \"$3\" > '" + state + "' ;;\n" +
		"  'config current-context') cat '" + state + "' ;;\n" +
		"  *readyz*) exit " + readyRC + " ;;\n" +
		"esac\n"
	if err := os.WriteFile(filepath.Join(dir, "kubectl"), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", dir+string(os.PathListSeparator)+"/usr/bin:/bin")
	t.Setenv("LOCAL_KUBERNETES_CONTEXT", "")
	return state
}

func current(t *testing.T, state string) string {
	b, _ := os.ReadFile(state)
	return strings.TrimSpace(string(b))
}

func TestLocalKubernetesSelectableWithNoLocalContext(t *testing.T) {
	fakeKubectl(t, "gke_proj_europe-west2_c1", true, false, "gke_proj_europe-west2_c1")
	if err := switchLocalKubernetesContext(); err != nil {
		t.Fatalf("no local cluster must not refuse the kubernetes scope: %v", err)
	}
}

func TestLocalKubernetesStoppedStillPointsKubectlAtLocal(t *testing.T) {
	state := fakeKubectl(t, "minikube gke_proj_europe-west2_c1", false, false, "gke_proj_europe-west2_c1")
	if err := switchLocalKubernetesContext(); err != nil {
		t.Fatalf("stopped minikube must not refuse the kubernetes scope: %v", err)
	}
	if got := current(t, state); got != "minikube" {
		t.Fatalf("kubectl left on %q -- must point at the local context, not a cloud cluster", got)
	}
}

func TestLocalKubernetesRunningIsSelected(t *testing.T) {
	state := fakeKubectl(t, "minikube gke_proj_europe-west2_c1", true, false, "gke_proj_europe-west2_c1")
	if err := switchLocalKubernetesContext(); err != nil {
		t.Fatalf("running minikube: %v", err)
	}
	if got := current(t, state); got != "minikube" {
		t.Fatalf("kubectl on %q, want minikube", got)
	}
}

func TestLocalKubernetesUseContextFailureRefuses(t *testing.T) {
	fakeKubectl(t, "minikube gke_proj_europe-west2_c1", true, true, "gke_proj_europe-west2_c1")
	if err := switchLocalKubernetesContext(); err == nil {
		t.Fatal("a failed kubectl use-context must refuse the scope (kubectl would stay on the cloud cluster)")
	}
}

func TestSetReconcilesEveryScope(t *testing.T) {
	src, err := os.ReadFile("manager.go")
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(src), "p != model.ProviderKubernetes") {
		t.Fatal("Set() skips reconciliation for Kubernetes -- the kubectl context would not follow the scope")
	}
}
