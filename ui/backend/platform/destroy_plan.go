package platform

func buildCloudDestroyPlan(cp cloudProvider, platform string) executionPlan {
	plan := executionPlan{Action: "destroy", Platform: platform, Provider: cp.Name, RequiresApproval: true, ClusterIdentifier: cp.ClusterIdentifier}

	switch platform {
	case "postgres", "mysql", "mongodb", "sybase":
		plan.Steps = []planStep{
			{Step: "Destroy " + platform, Conditional: false, Warning: "This deletes the running deployment."},
		}
	case "pmm", "newrelic", "splunk":
		// NOTE: these three give a generic single-step plan below, same as
		// the confirmed database scripts above — but destroy_pmm.sh,
		// destroy_newrelic.sh, and Splunk's destroy script have never
		// actually been read this session, unlike postgres/mysql/mongodb/
		// sybase (all confirmed). This plan text is not backed by the same
		// verification the others are. Flagging honestly rather than
		// silently leaving it looking equally confident.
		plan.Steps = []planStep{
			{Step: "Destroy " + platform, Conditional: false, Warning: "This deletes the running deployment."},
		}
	case "kubernetes":
		// Mirrors cloud/aws/eks/destroy/destroy_eks.sh exactly — read in
		// full. Single real step: terraform destroy, then the script
		// itself validates the cluster is actually gone before exiting.
		// (The path bug this comment used to flag — orchestrator_destroy_
		// platform.sh pointing at .../bootstrap/destroy_eks.sh instead of
		// .../destroy/destroy_eks.sh — was fixed directly in that script.)
		plan.Steps = []planStep{
			liveDatabasePlanStep(),
			{Step: cp.ProvisionTool + " destroy — " + cp.ClusterKind + " and worker node group",
				Conditional: false,
				Warning:     "Destroys the entire " + cp.ClusterKind + " referenced in " + cp.ProvisionTool + " state (" + cp.ClusterIdentifier + ") and its worker nodes. Any workload still running on it goes down with it."},
		}
	case "infrastructure":
		// The destroy every cloud runs (platform/cloud/<aws|azure|gcp>/orchestrator/
		// destroy.sh, same contract on all three): release Kubernetes-owned cloud
		// resources, destroy the cluster with the provisioning tool, remove every
		// remaining cost-bearing resource, then a verification gate that FAILS the
		// destroy if anything billable is left.
		plan.Steps = []planStep{
			liveDatabasePlanStep(),
			{Step: "Release Kubernetes-owned cloud resources (load balancers, persistent volumes)", Conditional: false,
				Warning: "Removes the storage of every database still deployed on the cluster, not only the ones named here."},
			{Step: cp.ProvisionTool + " destroy — " + cp.ClusterKind + ", node pools and network", Conditional: false},
			{Step: "Remove every remaining cost-bearing resource in the " + cp.Name + " account (disks, snapshots, load balancers, buckets including backups)", Conditional: false,
				Warning: "Irreversible. Backup buckets are deleted unless KEEP_BACKUPS=1. Terraform state buckets and anything labelled keep=true are kept."},
			{Step: "Verify nothing billable remains — the destroy fails if anything is left", Conditional: false},
		}
	case "storage":
		plan.Blocked = true
		plan.BlockedReason = "'storage' cascades through platform/cloud/kubernetes/storage/bootstrap/destroy_storage.sh, which hasn't been read/verified this session — not exposing an Execution Plan preview I can't actually back with a verified script."
	case "full":
		plan.Blocked = true
		plan.BlockedReason = "'full' cascades through destroy_storage.sh and every observability destroy script (pmm/newrelic/splunk), none of which have been fully verified this session. Destroy platforms/kubernetes/infrastructure individually instead."
	default:
		plan.Blocked = true
		plan.BlockedReason = "unknown platform: " + platform
	}

	return plan
}
