package execution

import "strings"

// dbplat-cluster-preflight
//
// withClusterPreflight puts platform/lib/cluster_preflight.sh in front of any
// action that works on Kubernetes (its command has a /kubernetes/ path). On the
// local Kubernetes scope that script stops with a plain message when Docker
// Desktop or minikube is not answering, instead of a misleading error from deep
// inside the action ("MySQL namespace not found"). Other scopes pass straight
// through (the script exits 0).
//
// Not wrapped: KUBERNETES DEPLOY (platform/local/minikube/ -- it starts the
// cluster) and RECOVER (recover_cluster.sh -- it has its own "not running" check).
func withClusterPreflight(script string) string {
	if !strings.Contains(script, "/kubernetes/") {
		return script
	}
	for _, skip := range []string{"platform/local/minikube/", "recover_cluster.sh", "cluster_preflight.sh"} {
		if strings.Contains(script, skip) {
			return script
		}
	}
	return "bash platform/lib/cluster_preflight.sh " + preflightQuote(script) + " && {\n" + script + "\n}"
}

// preflightQuote single-quotes s for bash.
func preflightQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", `'"'"'`) + "'"
}
