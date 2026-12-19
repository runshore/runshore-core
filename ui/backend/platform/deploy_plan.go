package platform

// buildCloudDeployPlan mirrors deploy_postgres/deploy_mysql/deploy_mongodb/
// deploy_sybase in platform/cloud/aws/bootstrap/deploy.sh step-for-step —
// which skip storage entirely (sybase, which only calls ensure_kubernetes).
// Provider-parameterized: cp carries whatever wording differs per cloud —
// the step SEQUENCE itself (what depends on what) is identical regardless
// of provider, confirmed from the real orchestrator script, which has no
// provider branching of its own at this level either.
func buildCloudDeployPlan(cp cloudProvider, platform string) executionPlan {
	plan := executionPlan{Action: "deploy", Platform: platform, Provider: cp.Name, RequiresApproval: true}

	switch platform {
	case "postgres":
		plan.Steps = []planStep{
			kubernetesPlanStep(cp),
			storagePlanStep(cp),
			metricsPlanStep(),
			{Step: "Deploy CNPG operator", Conditional: false},
			{Step: "Deploy PostgreSQL platform (CNPG cluster)", Conditional: false},
		}
	case "mysql":
		plan.Steps = []planStep{
			kubernetesPlanStep(cp),
			storagePlanStep(cp),
			{Step: "Deploy PXC operator", Conditional: false},
			{Step: "Deploy MySQL cluster", Conditional: false},
		}
	case "mongodb":
		plan.Steps = []planStep{
			kubernetesPlanStep(cp),
			storagePlanStep(cp),
			{Step: "Deploy MongoDB (deploy.sh)", Conditional: false},
		}
	case "sybase":
		// deploy_sybase() only calls ensure_kubernetes — no storage/metrics
		// dependency. Confirmed from the script, not assumed for symmetry.
		plan.Steps = []planStep{
			kubernetesPlanStep(cp),
			{Step: "Deploy Sybase", Conditional: false},
		}
	case "pmm", "newrelic", "splunk":
		plan.Steps = []planStep{
			kubernetesPlanStep(cp),
			{Step: "Deploy " + platform + " observability stack", Conditional: false},
		}
	case "kubernetes", "infrastructure":
		// Confirmed from platform/cloud/aws/orchestrator/deploy.sh: under
		// PLATFORM_TYPE=eks, run_infrastructure() and run_kubernetes() are
		// identical — both call deploy_eks.sh directly. Same real script
		// this session already read in full and fixed (added the missing
		// `aws eks update-kubeconfig` step), so both are equally safe to
		// give a real plan instead of the generic blocked message.
		plan.Steps = []planStep{
			{Step: cp.ProvisionTool + " apply — " + cp.ClusterKind + " and worker node group",
				Conditional: false,
				Warning:     "Provisions a real " + cp.ClusterKind + " on " + cp.Name + " if one doesn't already exist — real cost, ~10-15 minutes. No-ops if the cluster is already up."},
		}
	case "metrics":
		// deploy_metrics_server.sh was read in full this session and had
		// two real syntax bugs fixed there — confirmed working, not just
		// assumed safe.
		plan.Steps = []planStep{
			{Step: "Deploy metrics-server", Conditional: false},
		}
	case "storage", "full":
		// Real actions, but cluster/stack-wide and either unverified
		// (storage's deploy script has never been read this session) or
		// cascading through multiple such scripts (full). Deliberately
		// not given a granular step preview here rather than showing a
		// plan that understates the blast radius.
		plan.Blocked = true
		plan.BlockedReason = "'" + platform + "' is a cluster/stack-wide action, not a single database or tool — not yet exposed through the per-entity Execution Plan preview."
	default:
		plan.Blocked = true
		plan.BlockedReason = "unknown platform: " + platform
	}

	return plan
}

// cloudProvider carries whatever wording genuinely differs per cloud —
// cluster kind, provisioning tool, storage driver name. AWS is the only
// real, Implemented entry today. Adding a provider later means adding one
// entry here; buildCloudDeployPlan/buildCloudDestroyPlan/kubernetesPlanStep/
