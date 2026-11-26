package execution

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"
)

func TestShipResultsRunsOnceMoreWhenAskedWhileBusy(t *testing.T) {
	root := t.TempDir()
	os.MkdirAll(filepath.Join(root, "platform", "lib"), 0o755)
	os.WriteFile(filepath.Join(root, "platform", "lib", "ship_results.sh"), []byte("#!/bin/bash\n"), 0o755)
	var runs int32
	old := shipCommand
	shipCommand = func(ctx context.Context, repoRoot string) *exec.Cmd {
		atomic.AddInt32(&runs, 1)
		return exec.CommandContext(ctx, "sleep", "0.3")
	}
	defer func() { shipCommand = old }()
	go ShipResults(root)
	time.Sleep(50 * time.Millisecond)
	ShipResults(root) // busy: asks for one more run and returns at once
	ShipResults(root) // still busy: still just one more
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		shipMu.Lock()
		done := !shipRunning
		shipMu.Unlock()
		if done {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if got := atomic.LoadInt32(&runs); got != 2 {
		t.Fatalf("want 2 runs (the first + one more), got %d", got)
	}
}

func TestShipResultsSkipsWithoutScript(t *testing.T) {
	var runs int32
	old := shipCommand
	shipCommand = func(ctx context.Context, repoRoot string) *exec.Cmd {
		atomic.AddInt32(&runs, 1)
		return exec.CommandContext(ctx, "true")
	}
	defer func() { shipCommand = old }()
	ShipResults(t.TempDir())
	if runs != 0 {
		t.Fatalf("ran without platform/lib/ship_results.sh")
	}
}
