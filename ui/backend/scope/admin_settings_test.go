package scope

import (
	"os"
	"path/filepath"
	"testing"
)

// TestSettingReadsAdminStore: a value saved in ADMIN is seen by the scope
// switch (AWS region on a client machine, Oct 2026); environment wins.
func TestSettingReadsAdminStore(t *testing.T) {
	root := t.TempDir()
	backend := filepath.Join(root, "ui", "backend")
	store := filepath.Join(root, "shared", "secrets", "runtime")
	for _, d := range []string{backend, store} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	content := "# comment\nexport AWS_REGION=\"us-east-1\"\nAWS_REGION='eu-west-2'\nGCP_PROJECT=demo\nGCP_REGION=\n"
	if err := os.WriteFile(filepath.Join(store, "secrets.env"), []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Chdir(backend)
	for _, k := range []string{"AWS_REGION", "GCP_PROJECT", "GCP_REGION", "AZURE_AKS_CLUSTER"} {
		t.Setenv(k, "")
	}
	want := map[string]string{
		"AWS_REGION":        "eu-west-2",
		"GCP_PROJECT":       "demo",
		"GCP_REGION":        "",
		"AZURE_AKS_CLUSTER": "",
	}
	for k, v := range want {
		if got := setting(k); got != v {
			t.Errorf("setting(%q) = %q, want %q", k, got, v)
		}
	}
	t.Setenv("AWS_REGION", "ap-south-1")
	if got := setting("AWS_REGION"); got != "ap-south-1" {
		t.Errorf("environment must win: got %q", got)
	}
}
