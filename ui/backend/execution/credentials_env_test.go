package execution

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func ceStore(t *testing.T, content string) string {
	t.Helper()
	root := t.TempDir()
	p := CredentialStorePath(root)
	if err := os.MkdirAll(filepath.Dir(p), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	return root
}

func ceLookup(env []string, name string) (string, int) {
	val, n := "", 0
	for _, kv := range env {
		if strings.HasPrefix(kv, name+"=") {
			val = strings.TrimPrefix(kv, name+"=")
			n++
		}
	}
	return val, n
}

func TestCredentialEnvironmentInjectsStoreAndAliases(t *testing.T) {
	root := ceStore(t, "# comment\nNEW_RELIC_LICENSE_KEY=abc123licence\nPMM_SERVER_TOKEN=\"glsa_token_x\"\nexport GCP_PROJECT='my-proj'\n")
	env := CredentialEnvironment(root)
	for name, want := range map[string]string{
		"NEW_RELIC_LICENSE_KEY": "abc123licence",
		"NRIA_LICENSE_KEY":      "abc123licence", // the name older scripts read
		"PMM_SERVER_TOKEN":      "glsa_token_x",  // quotes removed
		"GCP_PROJECT":           "my-proj",
	} {
		if got, n := ceLookup(env, name); got != want || n != 1 {
			t.Errorf("%s = %q (%d times), want %q once", name, got, n, want)
		}
	}
}

func TestCredentialEnvironmentLeavesAWSLoginAlone(t *testing.T) {
	t.Setenv("AWS_REGION", "eu-west-2")
	root := ceStore(t, "AWS_ACCESS_KEY_ID=AKIAOLDKEY\nAWS_SECRET_ACCESS_KEY=old\nAWS_REGION=us-east-1\n")
	env := CredentialEnvironment(root)
	if got, _ := ceLookup(env, "AWS_ACCESS_KEY_ID"); got == "AKIAOLDKEY" {
		t.Error("the stored AWS key pair must not override the aws CLI login")
	}
	if got, _ := ceLookup(env, "AWS_REGION"); got != "eu-west-2" {
		t.Errorf("AWS_REGION = %q, the inherited value must be kept", got)
	}
}

func TestCredentialEnvironmentStoreWinsLastValueWinsEmptyIgnored(t *testing.T) {
	t.Setenv("PMM_SERVER_TOKEN", "from-backend-env")
	t.Setenv("NEW_RELIC_INSERT_KEY", "inherited")
	root := ceStore(t, "PMM_SERVER_TOKEN=first\nPMM_SERVER_TOKEN=second\nNEW_RELIC_INSERT_KEY=\n")
	env := CredentialEnvironment(root)
	if got, n := ceLookup(env, "PMM_SERVER_TOKEN"); got != "second" || n != 1 {
		t.Errorf("PMM_SERVER_TOKEN = %q (%d times), want the last stored value once", got, n)
	}
	if got, _ := ceLookup(env, "NEW_RELIC_INSERT_KEY"); got != "inherited" {
		t.Error("an empty stored value must not wipe an inherited one")
	}
}

func TestCredentialEnvironmentWithoutStore(t *testing.T) {
	env := CredentialEnvironment(t.TempDir())
	if len(env) != len(os.Environ()) {
		t.Errorf("no store: environment should be unchanged (%d vs %d)", len(env), len(os.Environ()))
	}
}

func TestScriptsStartedByTheRunnerSeeTheCredentials(t *testing.T) {
	root := ceStore(t, "NEW_RELIC_LICENSE_KEY=0123456789abcdef0123456789abcdefNRAL\n")
	cmd := exec.Command("bash", "-c", `printf '%s|%s' "${NRIA_LICENSE_KEY:-unset}" "${NEW_RELIC_LICENSE_KEY:-unset}"`)
	cmd.Dir = root
	cmd.Env = CredentialEnvironment(root)
	out, err := cmd.Output()
	if err != nil || string(out) != "0123456789abcdef0123456789abcdefNRAL|0123456789abcdef0123456789abcdefNRAL" {
		t.Fatalf("script saw %q (%v)", out, err)
	}
}
