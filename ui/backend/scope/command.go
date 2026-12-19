package scope

// dbplat-scope-timeout: every command the scope switch runs (aws, az, gcloud,
// kubectl) is stopped after scopeCommandTimeout. Without a limit, one CLI
// that waits forever (no credentials, no network, a prompt) held the scope
// lock for good and froze every scope request in the UI.

import (
	"context"
	"os/exec"
	"time"
)

// scopeCommandTimeout is a variable so tests can shorten it.
var scopeCommandTimeout = 20 * time.Second

// scopeCommand is exec.Command with a time limit. The process is killed when
// the limit is reached; Run/Output then return an error, which the callers
// already handle.
func scopeCommand(name string, args ...string) *exec.Cmd {
	ctx, cancel := context.WithTimeout(context.Background(), scopeCommandTimeout)
	cmd := exec.CommandContext(ctx, name, args...)
	cmd.WaitDelay = 2 * time.Second
	time.AfterFunc(scopeCommandTimeout+5*time.Second, cancel)
	return cmd
}
