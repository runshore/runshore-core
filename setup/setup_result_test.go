package main

import (
	"os"
	"path/filepath"
	"testing"
)

// TestWriteSetupResult: Finish tells setup.sh which environment was chosen,
// so setup can connect that cloud's CLI and check it is ready to deploy.
func TestWriteSetupResult(t *testing.T) {
	p := filepath.Join(t.TempDir(), "result")
	t.Setenv("DBPLAT_SETUP_RESULT", p)
	writeSetupResult("aws")
	b, err := os.ReadFile(p)
	if err != nil || string(b) != "aws\n" {
		t.Fatalf("result file = %q, %v; want \"aws\\n\"", b, err)
	}
	t.Setenv("DBPLAT_SETUP_RESULT", "")
	writeSetupResult("gcp") // no file asked for: nothing written, no panic
}
