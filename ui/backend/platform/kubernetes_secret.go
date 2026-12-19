package platform

import (
	"encoding/base64"
	"os/exec"
	"strings"
)

// KubectlGetSecretField retrieves and decodes a field from a Kubernetes
// Secret.
func KubectlGetSecretField(namespace, secretName, field string) (string, error) {
	out, err := exec.Command(
		"kubectl",
		"get",
		"secret",
		secretName,
		"-n",
		namespace,
		"-o",
		"jsonpath={.data."+field+"}",
	).Output()
	if err != nil {
		return "", err
	}

	decoded, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(out)))
	if err != nil {
		return "", err
	}

	return string(decoded), nil
}
