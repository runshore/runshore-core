package platform

import (
	"encoding/json"
	"os/exec"
)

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

// inspectContainer returns the parsed docker inspect output. A missing
// container is treated as "not deployed" rather than an error.
func InspectContainer(name string) (*dockerInspect, error, bool) {
	out, err := exec.Command("docker", "inspect", name).Output()
	if err != nil {
		return nil, nil, false
	}
	var results []dockerInspect
	if err := json.Unmarshal(out, &results); err != nil {
		return nil, err, false
	}
	if len(results) == 0 {
		return nil, nil, false
	}
	return &results[0], nil, true
}
