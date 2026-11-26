package platform

// cloudProvider describes the cloud-specific characteristics and orchestration
// entry points used by the Multi-Cloud execution layer.
type cloudProvider struct {
	Name                 string
	ClusterIdentifier    string
	ClusterKind          string
	ProvisionTool        string
	ProvisionScript      string
	StorageDriverLabel   string
	DeployOrchestrator   string
	ValidateOrchestrator string
	DestroyOrchestrator  string
	Implemented          bool
}

var cloudProviders = map[string]cloudProvider{
	"aws": {
		Name: "AWS",
		// Confirmed live this session: the real deployed cluster is
		// "database-assessment-platform-eks" (from Terraform's own
		// output: cluster_name = "database-assessment-platform-eks"),
		// matching Azure/GCP's naming convention below exactly. The
		// previous value here, "platform-eks-dev", was stale -- it's
		// what showed up wrong in the destroy confirmation modal and
		// contributed to the kubeconfig-name mismatch after deploy.
		ClusterIdentifier:    "database-assessment-platform-eks",
		ClusterKind:          "EKS cluster",
		ProvisionTool:        "Terraform",
		ProvisionScript:      "deploy_eks.sh",
		StorageDriverLabel:   "EBS CSI storage stack",
		DeployOrchestrator:   "platform/cloud/aws/orchestrator/deploy.sh",
		ValidateOrchestrator: "platform/cloud/aws/orchestrator/validate.sh",
		DestroyOrchestrator:  "platform/cloud/aws/orchestrator/destroy.sh",
		Implemented:          true,
	},
	"azure": {
		Name:                 "Azure",
		ClusterIdentifier:    "database-assessment-platform-aks",
		ClusterKind:          "AKS cluster",
		ProvisionTool:        "Terraform",
		ProvisionScript:      "deploy_aks.sh",
		StorageDriverLabel:   "Azure Disk CSI storage stack",
		DeployOrchestrator:   "platform/cloud/azure/orchestrator/deploy.sh",
		ValidateOrchestrator: "platform/cloud/azure/orchestrator/validate.sh",
		DestroyOrchestrator:  "platform/cloud/azure/orchestrator/destroy.sh",
		Implemented:          true,
	},
	"gcp": {
		Name:                 "Google Cloud",
		ClusterIdentifier:    "database-assessment-platform-gke",
		ClusterKind:          "GKE cluster",
		ProvisionTool:        "Terraform",
		ProvisionScript:      "deploy_gke.sh",
		StorageDriverLabel:   "GCE Persistent Disk CSI storage stack",
		DeployOrchestrator:   "platform/cloud/gcp/orchestrator/deploy.sh",
		ValidateOrchestrator: "platform/cloud/gcp/orchestrator/validate.sh",
		DestroyOrchestrator:  "platform/cloud/gcp/orchestrator/destroy.sh",
		Implemented:          true,
	},
}
