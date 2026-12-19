package platform

import (
	"os/exec"
	"strings"
)

// checkLiveDatabases returns the database namespaces that currently exist
// on the EKS cluster.
//
// Only ever called (via liveDatabasePlanStep) from destroy_plan.go's
// buildCloudDestroyPlan — confirmed the only caller, and that function is
// entirely EKS/AWS-specific. Previously ran bare `kubectl` with no
// --context, silently checking whatever the ambient current-context
// happened to be rather than EKS specifically. eksContext is defined in
// kubernetes_checks.go (same package) — see that file's comment for why
// it's a local duplicate of scope.Manager's constant rather than a
// cross-package import.
func checkLiveDatabases() []string {
	namespaces := []string{
		"postgres",
		"mysql",
		"mongodb",
	}

	live := make([]string, 0, len(namespaces))

	for _, ns := range namespaces {
		if err := exec.Command("kubectl", "--context="+eksContext, "get", "namespace", ns).Run(); err == nil {
			live = append(live, ns)
		}
	}

	return live
}

// liveDatabasePlanStep builds the execution-plan step warning when one or
// more database platforms are still deployed.
func liveDatabasePlanStep() planStep {
	live := checkLiveDatabases()

	step := planStep{
		Step:        "Check for live databases on this cluster",
		Conditional: true,
	}

	if len(live) == 0 {
		step.Status = "satisfied"
		return step
	}

	step.Status = "will_run"
	step.Warning = "Still deployed: " + strings.Join(live, ", ") +
		". This action has no awareness of them — their finalizers can get stuck as nodes drain, and once the cluster API server has gone there is no way to resolve them. Destroy these individually first from Database Operations."

	return step
}
