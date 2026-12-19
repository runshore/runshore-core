package ai

// settings_files.go -- ASK AI settings can be saved from the ADMIN page and take
// effect on the next question (no restart). Each value is looked up, in order:
//   1. shared/secrets/runtime/secrets.env   (written by ADMIN and setup)
//   2. shared/secrets/runtime/anthropic.env (older installs)
//   3. the process environment
//   4. shared/secrets/runtime/anthropic.env.example (shipped defaults, e.g. the
//      model; never used for the API key)
// Unit tests use the environment only, unless DBPLAT_SETTINGS_DIR is set.

import (
	"bufio"
	"os"
	"path/filepath"
	"strings"
)

func setting(name string) string {
	dir := settingsDir()
	if dir != "" {
		for _, f := range []string{"secrets.env", "anthropic.env"} {
			if v := readEnvValue(filepath.Join(dir, f), name); !isPlaceholder(v) {
				return v
			}
		}
	}
	if v := strings.TrimSpace(os.Getenv(name)); !isPlaceholder(v) {
		return v
	}
	if dir != "" && name != "ANTHROPIC_API_KEY" {
		if v := readEnvValue(filepath.Join(dir, "anthropic.env.example"), name); !isPlaceholder(v) {
			return v
		}
	}
	return ""
}

// isPlaceholder: empty, or a template value such as REPLACE_ME, CHANGE_ME,
// <your key>, your-key-here, ****.
func isPlaceholder(v string) bool {
	u := strings.ToUpper(strings.TrimSpace(v))
	return u == "" || strings.ContainsAny(u, "<>*") || strings.Contains(u, "REPLACE") ||
		strings.Contains(u, "CHANGE_ME") || strings.Contains(u, "CHANGEME") || strings.HasPrefix(u, "YOUR")
}

func settingsDir() string {
	if d := strings.TrimSpace(os.Getenv("DBPLAT_SETTINGS_DIR")); d != "" {
		return d
	}
	if strings.HasSuffix(os.Args[0], ".test") {
		return ""
	}
	var starts []string
	if wd, err := os.Getwd(); err == nil {
		starts = append(starts, wd)
	}
	if exe, err := os.Executable(); err == nil {
		starts = append(starts, filepath.Dir(exe))
	}
	for _, s := range starts {
		for d := s; ; d = filepath.Dir(d) {
			c := filepath.Join(d, "shared", "secrets", "runtime")
			if st, err := os.Stat(c); err == nil && st.IsDir() {
				return c
			}
			if filepath.Dir(d) == d {
				break
			}
		}
	}
	return ""
}

// readEnvValue returns NAME's value from a KEY=VALUE file (last one wins,
// "export " and surrounding quotes removed); "" if absent.
func readEnvValue(path, name string) string {
	f, err := os.Open(path)
	if err != nil {
		return ""
	}
	defer f.Close()
	val := ""
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		l := strings.TrimSpace(sc.Text())
		l = strings.TrimSpace(strings.TrimPrefix(l, "export "))
		if l == "" || strings.HasPrefix(l, "#") {
			continue
		}
		k, v, ok := strings.Cut(l, "=")
		if !ok || strings.TrimSpace(k) != name {
			continue
		}
		v = strings.TrimSpace(v)
		if len(v) >= 2 && ((v[0] == '"' && v[len(v)-1] == '"') || (v[0] == '\'' && v[len(v)-1] == '\'')) {
			v = v[1 : len(v)-1]
		}
		val = strings.TrimSpace(v)
	}
	return val
}

// SettingIsSet reports whether an ASK AI setting has a usable value, looked up exactly
// as ASK AI looks it up. The value itself is never returned. (runshore-setup-checklist-v1)
func SettingIsSet(name string) bool { return setting(name) != "" }
