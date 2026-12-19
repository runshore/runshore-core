package routes

// platform_state.go -- runshore-platform-gate-v1: is the selected scope's platform up?
//
//	GET /api/v1/environment/state/:scope
//
// runs platform/lib/platform_state.sh (read only) and answers
//
//	{"scope","ready","state","reason","context","nodes"}
//
// The UI blocks every workspace (CUSTOMER, INHOUSE, DEMO) until ready is true:
// RunShore's own platform must be deployed before any other action.

import (
	"context"
	"errors"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

const (
	platformStateScript  = "platform/lib/platform_state.sh"
	platformStateTimeout = 20 * time.Second
)

var platformStateRoot = execution.RepositoryRoot

var platformStateScopes = map[string]bool{"kubernetes": true, "aws": true, "azure": true, "gcp": true}

type platformState struct {
	Scope   string `json:"scope"`
	Ready   bool   `json:"ready"`
	State   string `json:"state"`
	Reason  string `json:"reason"`
	Context string `json:"context"`
	Nodes   string `json:"nodes"`
}

func platformStateHandler(c *gin.Context) {
	scope := strings.ToLower(strings.TrimSpace(c.Param("scope")))
	if !platformStateScopes[scope] {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Unknown scope. Use kubernetes, aws, azure or gcp."})
		return
	}
	root, err := platformStateRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), platformStateTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, "bash", filepath.Join(root, platformStateScript))
	cmd.Dir = root
	cmd.Env = append(os.Environ(), "SCOPE="+scope, "RESOLVE_SCOPE_READONLY=1")
	cmd.WaitDelay = time.Second
	out, _ := cmd.CombinedOutput()
	res := parsePlatformState(scope, string(out))
	if errors.Is(ctx.Err(), context.DeadlineExceeded) {
		res = platformState{Scope: scope, State: "down", Reason: "the platform check gave no answer within 20 s"}
	}
	c.JSON(http.StatusOK, res)
}

// parsePlatformState reads STATE=, CONTEXT=, NODES=, REASON= lines. Anything else is ignored;
// no STATE line means not ready.
func parsePlatformState(scope, out string) platformState {
	res := platformState{Scope: scope, State: "down", Reason: "the platform check gave no answer"}
	for _, line := range strings.Split(out, "\n") {
		k, v, ok := strings.Cut(strings.TrimSpace(line), "=")
		if !ok {
			continue
		}
		switch k {
		case "STATE":
			res.State = v
		case "CONTEXT":
			res.Context = v
		case "NODES":
			res.Nodes = v
		case "REASON":
			res.Reason = v
		}
	}
	res.Ready = res.State == "ready"
	return res
}
