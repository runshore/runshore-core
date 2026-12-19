package platform

import (
	"os/exec"
	"strings"
)

// eksContext is the confirmed, real EKS context name (from
// `kubectl config get-contexts`). These three functions are only ever
// called from the EKS/multicloud deploy-plan preview (execution_plan.go,
// alongside cloudProviders["aws"]) — never during local Kubernetes/Docker
// scope. Previously they ran bare `kubectl` with no --context at all,
// which meant they silently reported on whatever the ambient current-
// context happened to be at that moment rather than actually checking
// EKS — harmless by accident as long as someone had manually left the
// context on EKS, wrong otherwise. Pinning it explicitly here removes
// that dependency on ambient state entirely.
//
// This duplicates the same literal ARN already defined as awsEKSContext
// in ui/backend/scope/manager.go, rather than importing that package —
// manager.go's constant is unexported, and platform importing scope (or
// vice versa) isn't warranted for one shared string. If this drifts out
// of sync with manager.go's value, both need updating together; a shared
// constant in a small config/constants package is the natural fix if
// this needs to change often.
const eksContext = "arn:aws:eks:eu-west-2:772054156942:cluster/platform-eks-dev"

// kubernetesAvailable reports whether the EKS API is reachable.
func kubernetesAvailable() bool {
	if _, err := exec.LookPath("kubectl"); err != nil {
		return false
	}

	cmd := exec.Command("kubectl", "--context="+eksContext, "get", "--raw=/readyz", "--request-timeout=10s")
	return cmd.Run() == nil
}

// defaultStorageClassName returns the default StorageClass on EKS.
func defaultStorageClassName() string {
	out, err := exec.Command(
		"kubectl",
		"--context="+eksContext,
		"get",
		"storageclass",
		"-o",
		`jsonpath={range .items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")]}{.metadata.name}{"\n"}{end}`,
	).Output()
	if err != nil {
		return ""
	}

	return strings.SplitN(strings.TrimSpace(string(out)), "\n", 2)[0]
}

// metricsServerDeployed reports whether metrics-server is deployed on EKS.
func metricsServerDeployed() bool {
	cmd := exec.Command(
		"kubectl",
		"--context="+eksContext,
		"get",
		"deployment",
		"metrics-server",
		"-n",
		"kube-system",
	)

	return cmd.Run() == nil
}
