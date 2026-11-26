package ai

import (
	"os"
	"path/filepath"
	"testing"
)

func TestSettingLookupOrder(t *testing.T) {
	d := t.TempDir()
	w := func(f, s string) { _ = os.WriteFile(filepath.Join(d, f), []byte(s), 0o600) }
	t.Setenv("DBPLAT_SETTINGS_DIR", d)
	t.Setenv("ANTHROPIC_API_KEY", "from-env")
	t.Setenv("ANTHROPIC_MODEL", "")
	w("anthropic.env.example", "ANTHROPIC_API_KEY=<your key>\nANTHROPIC_MODEL=model-default\n")
	if got := setting("ANTHROPIC_API_KEY"); got != "from-env" {
		t.Fatalf("key = %q, want from-env", got)
	}
	if got := setting("ANTHROPIC_MODEL"); got != "model-default" {
		t.Fatalf("model = %q, want shipped default", got)
	}
	w("anthropic.env", "export ANTHROPIC_API_KEY='old-file'\nANTHROPIC_MODEL=model-file\n")
	w("secrets.env", "# saved by ADMIN\nANTHROPIC_API_KEY=\"admin-1\"\nANTHROPIC_API_KEY=\"admin-2\"\n")
	if got := setting("ANTHROPIC_API_KEY"); got != "admin-2" {
		t.Fatalf("key = %q, want the latest ADMIN value", got)
	}
	if got := setting("ANTHROPIC_MODEL"); got != "model-file" {
		t.Fatalf("model = %q, want model-file", got)
	}
	w("secrets.env", "ANTHROPIC_API_KEY=REPLACE_ME\n")
	if got := setting("ANTHROPIC_API_KEY"); got != "old-file" {
		t.Fatalf("key = %q, want a placeholder skipped", got)
	}
	w("anthropic.env.example", "ANTHROPIC_MODEL=REPLACE_ME\n")
	_ = os.Remove(filepath.Join(d, "anthropic.env"))
	if got := setting("ANTHROPIC_MODEL"); got != "" {
		t.Fatalf("model = %q, want placeholder ignored", got)
	}
	_ = os.Remove(filepath.Join(d, "secrets.env"))
	_ = os.Remove(filepath.Join(d, "anthropic.env"))
	t.Setenv("ANTHROPIC_API_KEY", "")
	if got := setting("ANTHROPIC_API_KEY"); got != "" {
		t.Fatalf("key = %q, want empty (the example is never used for the key)", got)
	}
}
