package model

// Provider identifies the leaf execution target selected by the orchestration UI.
//
// The scope model deliberately keeps the persisted value as the concrete
// execution target rather than persisting a parent "local" or "cloud" value.
// Parent classification is derived through IsLocal and IsCloud so the API,
// state file and UI remain deterministic.
//
// Local targets:
//
//	kubernetes  - local Kubernetes runtime (for example K3s)
//
// Cloud targets:
//
//	aws         - AWS cloud environment (typically EKS/EC2)
//	azure       - Azure cloud environment (typically AKS/Azure VM)
//	gcp         - Google Cloud environment (typically GKE/Compute Engine)
type Provider string

const (
	// ProviderDocker is retired in the containerd edition: never Valid.
	// Kept only until its remaining callers are removed (Docker removal phase 2).
	ProviderDocker     Provider = "docker"
	ProviderKubernetes Provider = "kubernetes"

	ProviderAWS   Provider = "aws"
	ProviderAzure Provider = "azure"
	ProviderGCP   Provider = "gcp"

	DefaultProvider = ProviderKubernetes
)

// Valid reports whether the provider is a supported execution target.
func (p Provider) Valid() bool {
	switch p {
	case ProviderKubernetes,
		ProviderAWS,
		ProviderAzure,
		ProviderGCP:
		return true
	default:
		return false
	}
}

// IsLocal reports whether the provider belongs to the LOCAL environment.
func (p Provider) IsLocal() bool {
	switch p {
	case ProviderKubernetes:
		return true
	default:
		return false
	}
}

// IsCloud reports whether the provider belongs to the CLOUD environment.
func (p Provider) IsCloud() bool {
	switch p {
	case ProviderAWS,
		ProviderAzure,
		ProviderGCP:
		return true
	default:
		return false
	}
}

// Environment returns the parent environment represented by the provider.
//
// The return values are deliberately stable API/domain values:
//
//	"local"
//	"cloud"
//	"" for an invalid provider
func (p Provider) Environment() string {
	if p.IsLocal() {
		return "local"
	}

	if p.IsCloud() {
		return "cloud"
	}

	return ""
}

// String returns the persisted provider value.
func (p Provider) String() string {
	return string(p)
}
