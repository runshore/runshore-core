package routes

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const goodLicence = "<license>\n  <signature>abc</signature>\n  <payload><type>enterprise</type></payload>\n</license>\n"

func TestSplunkLicenceValidation(t *testing.T) {
	cases := map[string]bool{
		goodLicence: true,
		"<?xml version=\"1.0\"?>\n" + goodLicence: true,
		"\xef\xbb\xbf" + goodLicence:              true,
		"":                                        false,
		"placeholder licence\n":                   false,
		"<html><license></html>":                  false,
		"<license>no end":                         false,
		strings.Repeat("x", 2<<20):                false,
	}
	for in, want := range cases {
		if got := validateSplunkLicense([]byte(in)) == nil; got != want {
			t.Errorf("validate(%.30q) = %v, want %v", in, got, want)
		}
	}
}

func TestLicenceWriteIsAtomicPrivateAndBacksUp(t *testing.T) {
	dir := t.TempDir()
	dest := filepath.Join(dir, "runtime", "splunk_enterprise.lic")
	if _, err := writeLicenseAtomically([]byte("old"), dest); err != nil {
		t.Fatal(err)
	}
	if _, err := writeLicenseAtomically([]byte(goodLicence), dest); err != nil {
		t.Fatal(err)
	}
	if b, _ := os.ReadFile(dest); string(b) != goodLicence {
		t.Fatal("licence not written")
	}
	if st, _ := os.Stat(dest); st.Mode().Perm() != 0o600 {
		t.Fatalf("mode %v, want 600", st.Mode().Perm())
	}
	baks, _ := filepath.Glob(dest + ".bak-*")
	if len(baks) != 1 {
		t.Fatalf("expected 1 backup, got %d", len(baks))
	}
	if _, err := os.Stat(dest + ".tmp"); !os.IsNotExist(err) {
		t.Fatal("temp file left behind")
	}
}

func TestSecretsEnvRoundTripDedupesAndIsPrivate(t *testing.T) {
	p := filepath.Join(t.TempDir(), "secrets.env")
	os.WriteFile(p, []byte("# c\nA_KEY=1\nB_KEY=x\nA_KEY=2\n"), 0o644)
	v, err := readSecretsEnv(p)
	if err != nil || v["A_KEY"] != "2" || len(v) != 2 {
		t.Fatalf("read: %v %v", v, err)
	}
	if err := writeSecretsEnv(p, v); err != nil {
		t.Fatal(err)
	}
	b, _ := os.ReadFile(p)
	if strings.Count(string(b), "A_KEY=") != 1 {
		t.Fatalf("not de-duplicated:\n%s", b)
	}
	if st, _ := os.Stat(p); st.Mode().Perm() != 0o600 {
		t.Fatalf("mode %v, want 600", st.Mode().Perm())
	}
}

func TestRegistryInvariants(t *testing.T) {
	seen := map[string]bool{}
	mustBeSecret := []string{"NEW_RELIC_LICENSE_KEY", "PMM_SERVER_TOKEN", "AWS_SECRET_ACCESS_KEY",
		"POSTGRES_AZURE_STORAGE_KEY", "NEW_RELIC_INSERT_KEY", "SPLUNK_ADMIN_PASSWORD"}
	secret := map[string]bool{}
	for _, d := range credentialRegistry {
		if seen[d.Key] {
			t.Errorf("duplicate registry key %s", d.Key)
		}
		seen[d.Key] = true
		secret[d.Key] = d.Secret
	}
	for _, k := range mustBeSecret {
		if seen[k] && !secret[k] {
			t.Errorf("%s must be Secret (its value would be returned to the browser)", k)
		}
	}
}

func TestUnknownKeyNotInRegistry(t *testing.T) {
	for _, d := range credentialRegistry {
		if d.Key == "ANYTHING_ELSE" {
			t.Fatal("unexpected")
		}
	}
	if scopeApplies([]string{"aws"}, "gcp") || !scopeApplies(nil, "gcp") {
		t.Fatal("scopeApplies wrong")
	}
}
