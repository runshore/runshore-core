package routes

import (
	"runtime"
	"testing"

	"database-assessment-platform/model"
)

func TestLocalKubernetesDirectory(t *testing.T) {
	cases := map[string]string{
		"linux":   "platform/local/k3s",
		"darwin":  "platform/local/minikube",
		"windows": "platform/local/minikube",
	}
	for goos, want := range cases {
		if got := localKubernetesDirectory(goos); got != want {
			t.Errorf("localKubernetesDirectory(%q) = %q, want %q", goos, got, want)
		}
	}
}

func TestEnvironmentScriptKubernetesFollowsTheOS(t *testing.T) {
	got, err := environmentScript(model.ProviderKubernetes, "deploy")
	if err != nil {
		t.Fatal(err)
	}
	want := localKubernetesDirectory(runtime.GOOS) + "/deploy.sh"
	if got != want {
		t.Errorf("environmentScript(kubernetes, deploy) = %q, want %q", got, want)
	}
}
