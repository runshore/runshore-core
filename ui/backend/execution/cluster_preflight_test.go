package execution

import (
	"os/exec"
	"strings"
	"testing"
)

func TestClusterPreflightWrapsKubernetesActions(t *testing.T) {
	for _, s := range []string{
		"bash observability/splunk/registration/kubernetes/mysql/unregister.sh",
		"SCOPE=kubernetes bash observability/pmm/registration/kubernetes/mysql/unregister.sh",
		"db-platform/mysql/pitr/kubernetes/run_pitr_demo.sh",
	} {
		got := withClusterPreflight(s)
		if !strings.HasPrefix(got, "bash platform/lib/cluster_preflight.sh ") || !strings.HasSuffix(got, "{\n"+s+"\n}") {
			t.Errorf("not wrapped: %q -> %q", s, got)
		}
	}
}

func TestClusterPreflightLeavesOthersAlone(t *testing.T) {
	for _, s := range []string{
		"platform/local/minikube/deploy.sh",
		"SCOPE=kubernetes db-platform/mysql/deploy/kubernetes/recover_cluster.sh",
		"bash observability/pmm/deploy/docker/validate.sh",
		"bash platform/lib/cluster_preflight.sh 'x/kubernetes/y'",
	} {
		if got := withClusterPreflight(s); got != s {
			t.Errorf("should not wrap %q, got %q", s, got)
		}
	}
}

// The wrapped command must run the original exactly once when the preflight
// passes, never when it fails, and keep quotes and ';' chains intact.
func TestClusterPreflightShellBehaviour(t *testing.T) {
	orig := `echo "it's /kubernetes/ ok"; echo second`
	wrapped := withClusterPreflight(orig)
	run := func(pre string) string {
		// stand-in for the real preflight script: a function named bash
		script := "bash() { " + pre + "; }\n" + wrapped
		out, _ := exec.Command("/bin/bash", "-c", script).CombinedOutput()
		return string(out)
	}
	if got := run("return 0"); got != "it's /kubernetes/ ok\nsecond\n" {
		t.Errorf("pass: got %q", got)
	}
	if got := run("return 1"); got != "" {
		t.Errorf("fail: the action ran anyway: %q", got)
	}
}
