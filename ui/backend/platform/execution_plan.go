package platform

import (
	"os"
	"strings"
)

const defaultCloudProvider = "aws"

// resolveCloudProvider returns the configured cloud provider from
// shared/env/platform.env. If the configuration file cannot be read or
// does not specify a provider, AWS is used.
func resolveCloudProvider(repoRoot string) string {
	data, err := os.ReadFile(repoRoot + "/shared/env/platform.env")
	if err != nil {
		return defaultCloudProvider
	}

	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		line = strings.TrimPrefix(line, "export ")

		if !strings.HasPrefix(line, "CLOUD_PROVIDER=") {
			continue
		}

		value := strings.TrimPrefix(line, "CLOUD_PROVIDER=")
		value = strings.Trim(value, `"'`)

		if value != "" {
			return value
		}
	}

	return defaultCloudProvider
}

func kubernetesPlanStep(cp cloudProvider) planStep {
	step := planStep{
		Step:        "Check Kubernetes API reachable",
		Conditional: true,
	}

	if kubernetesAvailable() {
		step.Status = "satisfied"
	} else {
		step.Status = "will_run"
		step.IfNeeded = "Provision " + cp.ClusterKind +
			" via " + cp.ProvisionTool +
			" (" + cp.ProvisionScript + ")"
		step.Warning = "REAL " + cp.Name +
			" COST — full " + cp.ClusterKind +
			" provision if not already up"
	}

	return step
}

func storagePlanStep(cp cloudProvider) planStep {
	step := planStep{
		Step:        "Check default StorageClass exists",
		Conditional: true,
	}

	if defaultStorageClassName() != "" {
		step.Status = "satisfied"
	} else {
		step.Status = "will_run"
		step.IfNeeded = "Deploy " + cp.StorageDriverLabel
	}

	return step
}

func metricsPlanStep() planStep {
	step := planStep{
		Step:        "Check metrics-server deployed",
		Conditional: true,
	}

	if metricsServerDeployed() {
		step.Status = "satisfied"
	} else {
		step.Status = "will_run"
		step.IfNeeded = "Deploy metrics-server"
	}

	return step
}
