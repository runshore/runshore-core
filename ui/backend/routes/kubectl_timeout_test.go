package routes

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// dbplat-kubectl-timeout: a kubectl that hangs must not stall the request.
func TestCurrentKubectlContextTimesOut(t *testing.T) {
	bin := t.TempDir()
	slow := "#!/bin/sh\nsleep 10\necho never\n"
	if err := os.WriteFile(filepath.Join(bin, "kubectl"), []byte(slow), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", bin+string(os.PathListSeparator)+os.Getenv("PATH"))
	old := kubectlContextTimeout
	kubectlContextTimeout = 300 * time.Millisecond
	defer func() { kubectlContextTimeout = old }()

	start := time.Now()
	_, err := currentKubectlContext()
	took := time.Since(start)
	if err == nil || !strings.Contains(err.Error(), "took longer than") {
		t.Fatalf("want a timeout error, got %v", err)
	}
	if took > 3*time.Second {
		t.Fatalf("returned after %s, want about %s", took, kubectlContextTimeout)
	}
}

func TestCurrentKubectlContextNormal(t *testing.T) {
	bin := t.TempDir()
	fast := "#!/bin/sh\necho k3s\n"
	if err := os.WriteFile(filepath.Join(bin, "kubectl"), []byte(fast), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", bin+string(os.PathListSeparator)+os.Getenv("PATH"))
	got, err := currentKubectlContext()
	if err != nil || got != "k3s" {
		t.Fatalf("want k3s, got %q %v", got, err)
	}
}
