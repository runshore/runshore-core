package scope

import "database-assessment-platform/model"

// Normalize converts the externally supplied scope/provider value into the
// canonical domain provider.
//
// Supported execution targets:
//
//	Local:
//	  docker
//	  kubernetes
//	  vm
//
//	Cloud:
//	  aws
//	  azure
//	  gcp
//
// The legacy "multicloud" value is intentionally not accepted. AWS, Azure
// and GCP are independent cloud targets; "cloud" is derived from the
// selected provider by model.Provider.Environment().
func Normalize(provider string) model.Provider {
	switch provider {
	case string(model.ProviderDocker):
		return model.ProviderDocker

	case string(model.ProviderKubernetes):
		return model.ProviderKubernetes

	case string(model.ProviderAWS):
		return model.ProviderAWS

	case string(model.ProviderAzure):
		return model.ProviderAzure

	case string(model.ProviderGCP):
		return model.ProviderGCP

	default:
		return ""
	}
}

// Valid reports whether the supplied value resolves to a supported provider.
func Valid(provider string) bool {
	return Normalize(provider).Valid()
}

// Environment returns the parent environment for a provider.
//
// Returns:
//
//	local
//	cloud
//	"" for an invalid provider
func Environment(provider string) string {
	return Normalize(provider).Environment()
}
