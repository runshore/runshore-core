package execution

// credentials_env.go -- hand the ADMIN credential store to every script the
// platform runs (2026-10-09).
//
// Before this, scripts started by the runner inherited only the backend's own
// environment, so a key saved in the ADMIN panel (or the setup wizard) was
// invisible to almost every deploy and registration script. Now every
// RunScript / RunScriptQuiet / RunScriptAsync call gets:
//
//	the backend's environment
//	+ every credential stored in shared/secrets/runtime/secrets.env
//	+ alias names the older scripts still read (NEW_RELIC_LICENSE_KEY is
//	  also given as NRIA_LICENSE_KEY)
//
// Not injected: the AWS key pair and region. Exported AWS_* variables
// override the aws CLI's own login and profile for every script, which would
// silently switch the AWS identity or region the platform uses. Scripts that
// need the ADMIN AWS values keep sourcing secrets.env as they do today.
//
// Values are never logged. A missing or unreadable store simply adds nothing.

import (
	"bufio"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

// credentialAliases: stored key -> extra names older scripts read.
var credentialAliases = map[string][]string{
	"NEW_RELIC_LICENSE_KEY": {"NRIA_LICENSE_KEY"},
}

// notInjected would override the aws CLI's own login, profile or region.
var notInjected = map[string]bool{
	"AWS_ACCESS_KEY_ID":     true,
	"AWS_SECRET_ACCESS_KEY": true,
	"AWS_SESSION_TOKEN":     true,
	"AWS_REGION":            true,
	"AWS_DEFAULT_REGION":    true,
	"AWS_PROFILE":           true,
}

var storeLine = regexp.MustCompile(`^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$`)

// CredentialStorePath is the ADMIN store the panel and the setup wizard write.
func CredentialStorePath(repoRoot string) string {
	return filepath.Join(repoRoot, "shared", "secrets", "runtime", "secrets.env")
}

// storedCredentials reads the store: last value wins (like `source`), empty
// values are ignored, one level of matching surrounding quotes is removed.
func storedCredentials(repoRoot string) map[string]string {
	values := map[string]string{}
	f, err := os.Open(CredentialStorePath(repoRoot))
	if err != nil {
		return values
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 64*1024), 1024*1024)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		m := storeLine.FindStringSubmatch(line)
		if m == nil {
			continue
		}
		v := strings.TrimSpace(m[2])
		if len(v) >= 2 && (v[0] == '"' || v[0] == '\'') && v[len(v)-1] == v[0] {
			v = v[1 : len(v)-1]
		}
		if v == "" {
			delete(values, m[1])
			continue
		}
		values[m[1]] = v
	}
	return values
}

// CredentialEnvironment returns the environment for a script: the backend's
// own environment with the stored credentials (and their aliases) on top.
// A stored value replaces an inherited one of the same name.
func CredentialEnvironment(repoRoot string) []string {
	add := map[string]string{}
	for k, v := range storedCredentials(repoRoot) {
		if notInjected[k] {
			continue
		}
		add[k] = v
		for _, alias := range credentialAliases[k] {
			add[alias] = v
		}
	}
	env := make([]string, 0, len(os.Environ())+len(add))
	for _, kv := range os.Environ() {
		name := kv
		if i := strings.IndexByte(kv, '='); i >= 0 {
			name = kv[:i]
		}
		if _, replaced := add[name]; replaced {
			continue
		}
		env = append(env, kv)
	}
	for k, v := range add {
		env = append(env, k+"="+v)
	}
	return env
}
