package lifecycle

import (
	"os/exec"
	"strings"
)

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

	state := &ResourceState{}

	// Phase 1
	// Docker runtime discovery

	container := req.Platform + "-assessment"

	output, err := exec.Command(
		"docker",
		"inspect",
		"-f",
		"{{.State.Running}}",
		container,
	).CombinedOutput()

	// Container does not exist
	if err != nil {
		return state, nil
	}

	state.Exists = true

	if strings.TrimSpace(string(output)) == "true" {
		state.Running = true
		state.Healthy = true
	}

	return state, nil
}
