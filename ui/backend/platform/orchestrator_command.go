package platform

import "fmt"

// OrchestratorCommand builds the exact command the orchestrator routes run
// ("<script> <target>"), so the environment controls and the orchestrator
// routes share one source of truth for cloud lifecycle actions.
// target is ignored for "validate".
func OrchestratorCommand(providerKey, action, target string) (string, error) {
	_, script, err := executableOrchestrator(providerKey, action)
	if err != nil {
		return "", err
	}

	switch action {
	case "validate":
		return script, nil
	case "deploy":
		if !validDeployActions[target] {
			return "", fmt.Errorf("invalid deploy platform action: %q", target)
		}
	case "destroy":
		if !validDestroyActions[target] {
			return "", fmt.Errorf("invalid destroy platform action: %q", target)
		}
	}

	return fmt.Sprintf("%s %s", script, target), nil
}
