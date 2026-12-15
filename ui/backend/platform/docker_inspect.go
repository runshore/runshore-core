package platform

// dockerInspect represents the subset of `docker inspect` output required
// by the platform package.
type dockerInspect struct {
	Name  string `json:"Name"`
	State struct {
		Running bool `json:"Running"`
	} `json:"State"`
	Config struct {
		Env []string `json:"Env"`
	} `json:"Config"`
	NetworkSettings struct {
		Ports map[string][]struct {
			HostIP   string `json:"HostIp"`
			HostPort string `json:"HostPort"`
		} `json:"Ports"`
	} `json:"NetworkSettings"`
}

// InspectContainer always reports "not deployed" (found=false): the containerd
// edition runs no Docker containers. Kept so existing callers compile unchanged.
func InspectContainer(name string) (*dockerInspect, error, bool) {
	// RunShore containerd edition: there are no Docker containers to inspect.
	return nil, nil, false
}
