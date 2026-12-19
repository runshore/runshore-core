package execution

// ship_results.go (dbplat-results-ship) -- after every action run from the app, new
// test results (PITR, FAILOVER, REPLICATION evidence) are added to the results ledger
// and sent to every deployed monitoring tool: platform/lib/ship_results.sh.
// One run at a time; an action that finishes while one is running asks for one more.

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"sync"
	"time"
)

var (
	shipMu      sync.Mutex
	shipRunning bool
	shipAgain   bool
)

// shipCommand is replaced in tests.
var shipCommand = func(ctx context.Context, repoRoot string) *exec.Cmd {
	cmd := exec.CommandContext(ctx, "bash", filepath.Join(repoRoot, "platform", "lib", "ship_results.sh"))
	cmd.Dir = repoRoot
	cmd.Env = CredentialEnvironment(repoRoot)
	return cmd
}

// ShipResults runs the results shipper in the background caller's goroutine.
func ShipResults(repoRoot string) {
	if _, err := os.Stat(filepath.Join(repoRoot, "platform", "lib", "ship_results.sh")); err != nil {
		return
	}
	shipMu.Lock()
	if shipRunning {
		shipAgain = true
		shipMu.Unlock()
		return
	}
	shipRunning = true
	shipMu.Unlock()
	for {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
		_ = shipCommand(ctx, repoRoot).Run()
		cancel()
		shipMu.Lock()
		if !shipAgain {
			shipRunning = false
			shipMu.Unlock()
			return
		}
		shipAgain = false
		shipMu.Unlock()
	}
}
