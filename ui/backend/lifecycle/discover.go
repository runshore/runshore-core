package lifecycle

type LifecycleRequest struct {
	Platform    string
	Action      string
	Environment string
	Target      string
}

type ResourceState struct {
	Exists  bool
	Running bool
	Healthy bool
}

func Discover(req LifecycleRequest) (*ResourceState, error) {
	// containerd edition: there is no Docker container to inspect; nothing is
	// reported as existing, running or healthy (as before on a Kubernetes-only host).
	return &ResourceState{}, nil
}
