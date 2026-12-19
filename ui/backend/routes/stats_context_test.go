package routes

import "testing"

// Cloud contexts carry the account / project: pick this machine's context for the cluster.
func TestPickKubeContext(t *testing.T) {
	ctx := []string{"minikube", "arn:aws:eks:eu-west-2:111122223333:cluster/database-assessment-platform-eks",
		"gke_p_europe-west2_database-assessment-platform-gke", "database-assessment-platform-aks", ""}
	cases := map[string]string{
		"database-assessment-platform-eks": "arn:aws:eks:eu-west-2:111122223333:cluster/database-assessment-platform-eks",
		"database-assessment-platform-gke": "gke_p_europe-west2_database-assessment-platform-gke",
		"database-assessment-platform-aks": "database-assessment-platform-aks",
		"minikube":                         "minikube",
		"not-here":                         "not-here",
	}
	for in, want := range cases {
		if got := pickKubeContext(in, ctx); got != want {
			t.Errorf("pickKubeContext(%q) = %q, want %q", in, got, want)
		}
	}
}
