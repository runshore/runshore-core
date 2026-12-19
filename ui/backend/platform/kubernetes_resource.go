package platform

import "os/exec"

// KubectlResourceExists reports whether a named Kubernetes resource exists
// in the currently selected kubectl context.
//
// This intentionally does not pin an EKS context. Connection information is
// used across local Kubernetes and cloud scopes and must inspect the active
// cluster selected by the platform.
func KubectlResourceExists(resource, namespace, name string) bool {
	return exec.Command(
		"kubectl",
		"get",
		resource,
		name,
		"-n",
		namespace,
	).Run() == nil
}

// KubectlNamespaceExists reports whether a Kubernetes namespace exists in
// the currently selected kubectl context.
func KubectlNamespaceExists(namespace string) bool {
	return exec.Command(
		"kubectl",
		"get",
		"namespace",
		namespace,
	).Run() == nil
}
