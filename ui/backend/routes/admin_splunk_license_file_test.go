package routes

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSplunkLicenseFileMissingOrEmpty(t *testing.T) {
	dir := t.TempDir()
	if got := splunkLicenseFileAt(filepath.Join(dir, "none.lic")); got.Uploaded {
		t.Fatalf("missing file reported as uploaded: %+v", got)
	}
	empty := filepath.Join(dir, "empty.lic")
	if err := os.WriteFile(empty, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	if got := splunkLicenseFileAt(empty); got.Uploaded {
		t.Fatalf("empty file reported as uploaded: %+v", got)
	}
	if got := splunkLicenseFileAt(dir); got.Uploaded {
		t.Fatalf("a directory reported as uploaded: %+v", got)
	}
}

func TestSplunkLicenseFileUploadedNeverLeaksContent(t *testing.T) {
	path := filepath.Join(t.TempDir(), "splunk_enterprise.lic")
	const secret = "<license><signature>s3cr3t-signature</signature></license>"
	if err := os.WriteFile(path, []byte(secret), 0o600); err != nil {
		t.Fatal(err)
	}
	got := splunkLicenseFileAt(path)
	if !got.Uploaded || got.UploadedAt == "" {
		t.Fatalf("uploaded file not reported: %+v", got)
	}
	b, _ := json.Marshal(got)
	if strings.Contains(string(b), "s3cr3t") {
		t.Fatalf("licence content leaked: %s", b)
	}
}

func TestCredentialDescriptionsHaveNoDeveloperNotes(t *testing.T) {
	for _, def := range credentialRegistry {
		d := strings.ToLower(def.Description)
		for _, bad := range []string{"--", "confirmed", "this session", "actual content", "explicitly state", "helm"} {
			if strings.Contains(d, bad) {
				t.Errorf("%s description contains a developer note (%q): %s", def.Key, bad, def.Description)
			}
		}
	}
}
